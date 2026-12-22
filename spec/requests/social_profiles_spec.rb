# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Linking social profiles", type: :request do
  let(:user) { create(:user, :verified) }

  around do |example|
    OmniAuth.config.test_mode = true
    example.run
  ensure
    OmniAuth.config.mock_auth[:github] = nil
    OmniAuth.config.test_mode = false
  end

  before do
    Flipper.enable(:github_student_status)
    allow(GithubStudentStatus).to receive(:fetch).and_return(nil)
  end

  def mock_github(uid: "583231", nickname: "octocat")
    OmniAuth.config.mock_auth[:github] = OmniAuth::AuthHash.new(provider: "github", uid: uid, info: { nickname: nickname },
                                                                credentials: { token: "gh-token" })
  end

  def record_meta = Nokogiri::HTML(response.body).at_css(".record-meta").text.squish

  # The request phase, then the callback that OmniAuth's test mode redirects to.
  def link_github(**)
    mock_github(**)
    post "/auth/github"
    follow_redirect!
  end

  context "when the user is signed in" do
    before { sign_in_via_magic_link(user) }

    it "links the page from the profile" do
      get profile_path

      expect(response.body).to include(social_profiles_path)
    end

    it "offers GitHub and lets the page post to GitHub" do
      get social_profiles_path

      expect(response.body).to include("Link GitHub")
      expect(response.headers["Content-Security-Policy"]).to include("form-action 'self' https://github.com")
    end

    # Turbo Drive swaps the body but keeps the CSP of the page it came from,
    # whose form-action is only 'self'. The page must load in full.
    it "makes Turbo Drive load the page in full, so its CSP applies" do
      get social_profiles_path

      expect(response.body).to include('<meta name="turbo-visit-control" content="reload">')
    end

    it "links a GitHub account and emails the user" do
      expect { link_github }
        .to change { user.social_profiles.count }.by(1)
        .and have_enqueued_mail(UserMailer, :social_profile_linked)

      expect(response).to redirect_to(social_profiles_path)
      expect(user.social_profiles.sole).to have_attributes(provider: "github", uid: "583231", username: "octocat")

      get social_profiles_path
      expect(response.body).to include("https://github.com/octocat")
      expect(response.body).not_to include("Link GitHub")
    end

    it "refreshes the username when the same account is linked again, without a new email" do
      link_github
      get social_profiles_path
      expect(response.body).to include("Refresh")

      expect { link_github(nickname: "octocat-renamed") }.not_to have_enqueued_mail(UserMailer, :social_profile_linked)

      expect(user.social_profiles.sole.username).to eq("octocat-renamed")
      expect(flash[:notice]).to match(/refreshed/)
    end

    it "replaces the account with another one and emails the user" do
      link_github

      expect { link_github(uid: "999", nickname: "other-account") }
        .to have_enqueued_mail(UserMailer, :social_profile_linked)

      expect(user.social_profiles.sole).to have_attributes(uid: "999", username: "other-account")
    end

    it "saves the student status that GitHub gives for the sign-in token" do
      allow(GithubStudentStatus).to receive(:fetch).with("gh-token").and_return(true)

      link_github

      expect(user.social_profiles.sole).to have_attributes(student: true, student_checked_at: be_present)
      get social_profiles_path
      expect(record_meta).to include("· verified student, checked")
    end

    it "does not ask for the student status or mention it while the flag is off" do
      Flipper.disable(:github_student_status)
      expect(GithubStudentStatus).not_to receive(:fetch)

      link_github

      expect(user.social_profiles.sole.student).to be_nil
      get social_profiles_path
      expect(response.body).not_to include("student")
      expect(response.body).to include("username on the site.")
    end

    it "asks for one member when the flag is on for that member only" do
      Flipper.disable(:github_student_status)
      Flipper.enable_actor(:github_student_status, user)
      allow(GithubStudentStatus).to receive(:fetch).and_return(true)

      link_github

      expect(user.social_profiles.sole.student).to be(true)
    end

    it "still says that a status is kept when the flag is turned off later" do
      allow(GithubStudentStatus).to receive(:fetch).and_return(true)
      link_github
      Flipper.disable(:github_student_status)

      get social_profiles_path

      expect(response.body).to include("whether GitHub verified you as a student.", "verified student, checked")
    end

    it "links the account without a student status when GitHub does not say" do
      link_github

      expect(user.social_profiles.sole).to have_attributes(student: nil, student_checked_at: nil)
      get social_profiles_path
      expect(record_meta).not_to include("student")
    end

    it "says when GitHub does not list the member as a student" do
      allow(GithubStudentStatus).to receive(:fetch).and_return(false)

      link_github

      get social_profiles_path
      expect(record_meta).to include("· not a verified student, checked")
    end

    it "still emails the user when the account is unlinked before the email job runs" do
      link_github
      delete social_profile_path(user.social_profiles.sole)

      expect { perform_enqueued_jobs }.to change { ActionMailer::Base.deliveries.count }.by(1)
      expect(ActionMailer::Base.deliveries.last.text_part.body.to_s).to include("octocat")
    end

    it "explains a callback without an account" do
      get "/auth/github/callback"

      expect(response).to redirect_to(social_profiles_path)
      expect(flash[:alert]).to match(/couldn't link/)
    end

    it "refuses an account that another user linked" do
      create(:user, :verified).social_profiles.create!(provider: "github", uid: "583231", username: "octocat")

      expect { link_github }.not_to(change(SocialProfile, :count))

      expect(flash[:alert]).to match(/already linked to another Weave account/)
    end

    it "explains a failed sign-in on the site" do
      OmniAuth.config.mock_auth[:github] = :access_denied
      post "/auth/github"
      follow_redirect!
      follow_redirect!

      expect(response).to redirect_to(social_profiles_path)
      expect(flash[:alert]).to match(/couldn't link/)
    end

    it "refuses the request phase without the CSRF token" do
      ActionController::Base.allow_forgery_protection = true
      mock_github
      post "/auth/github"

      expect(response.location.to_s).not_to include("/auth/github/callback")
    ensure
      ActionController::Base.allow_forgery_protection = false
    end

    it "unlinks an account" do
      profile = user.social_profiles.create!(provider: "github", uid: "583231", username: "octocat")

      expect { delete social_profile_path(profile) }.to change { user.social_profiles.count }.by(-1)

      expect(response).to redirect_to(social_profiles_path)
    end

    # The page asks Turbo for a full load, so a Turbo form would lose the
    # notice on the way back. The Unlink form submits natively.
    it "submits Unlink without Turbo, so the notice shows after the redirect" do
      profile = user.social_profiles.create!(provider: "github", uid: "583231", username: "octocat")

      get social_profiles_path

      unlink_form = Nokogiri::HTML(response.body).at_css("form[action='#{social_profile_path(profile)}']")
      expect(unlink_form["data-turbo"]).to eq("false")
      expect(unlink_form["data-controller"]).to eq("confirm-submit")
    end

    it "does not unlink another user's account" do
      other_profile = create(:user, :verified).social_profiles.create!(provider: "github", uid: "1", username: "other")

      expect { delete social_profile_path(other_profile) }.not_to(change(SocialProfile, :count))

      expect(flash[:alert]).to eq("Social profile not found.")
    end
  end

  context "when the user is signed out" do
    it "sends the callback to sign in and links nothing" do
      mock_github
      get "/auth/github/callback"

      expect(response).to redirect_to(login_path)
      expect(SocialProfile.count).to eq(0)
    end
  end

  it "shows the student status and its date on the admin user page" do
    user.social_profiles.create!(provider: "github", uid: "583231", username: "octocat", student: true, student_checked_at: Time.current)
    sign_in_via_magic_link(create(:user, :owner, :verified))

    get admin_user_path(user)

    expect(Nokogiri::HTML(response.body).text.squish).to include("octocat · verified student, checked")
  end

  context "when an admin impersonates the user" do
    let(:admin) { create(:user, :owner, :verified) }

    before do
      sign_in_via_magic_link(admin)
      post impersonate_admin_user_path(user)
    end

    it "refuses to link an account" do
      expect { link_github }.not_to(change(SocialProfile, :count))
      expect(flash[:alert]).to match(/while impersonating/)
    end

    it "refuses to unlink an account" do
      profile = user.social_profiles.create!(provider: "github", uid: "583231", username: "octocat")

      expect { delete social_profile_path(profile) }.not_to(change(SocialProfile, :count))
      expect(flash[:alert]).to match(/while impersonating/)
    end
  end
end
