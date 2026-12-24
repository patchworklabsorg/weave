# frozen_string_literal: true

require "rails_helper"

# The visit that led to a signup belongs to the new account, so an admin sees
# which link or app brought the person. Ahoy skips a request without a browser
# user agent as a bot, so these requests send one.
RSpec.describe "Signup visit", type: :request do
  let(:headers) do
    { "HTTP_USER_AGENT" => "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36" }
  end

  def sign_up
    post signup_path, params: { user: { first_name: "Ada", last_name: "Lovelace", email: "ada@example.com", birthday: "1990-12-10" } }, headers: headers
    User.find_by!(email: "ada@example.com")
  end

  it "keeps the UTM values of the first page the person opened" do
    get slack_onboarding_path, params: { utm_source: "patchworklabs.org", utm_medium: "website", utm_content: "nav" }, headers: headers
    get signup_path, headers: headers

    expect(sign_up.signup_visit.origin).to eq("source: patchworklabs.org, medium: website, content: nav")
  end

  it "names the app that sent the person to sign in" do
    app = create(:oauth_application, name: "Krater")
    get "/oauth/authorize", params: { client_id: app.uid, redirect_uri: app.redirect_uri, response_type: "code", scope: "openid" }, headers: headers

    expect(sign_up.signup_visit.origin).to eq("app: Krater")
  end

  it "survives a landing page that is not a normal authorize request" do
    ["%00", "%FF", "", "x&#{"a&" * 4500}", "[]=x"].each do |client_id|
      visit = Ahoy::Visit.new(landing_page: "https://weave.example.org/oauth/authorize?client_id=#{client_id}")

      expect(visit.origin).to be_nil
    end
  end

  it "puts the origin in the member's export" do
    get signup_path, params: { utm_source: "boston-hacks" }, headers: headers

    expect(Takeout.build(sign_up).dig("categories", "account_profile", "data", "signed_up_from")).to eq("source: boston-hacks")
  end

  it "ignores an old visit that an account merge brought in" do
    user = create(:user, :verified)
    Ahoy::Visit.create!(user:, visit_token: SecureRandom.uuid, started_at: 2.days.ago, utm_source: "user_mailer")

    expect(user.signup_visit).to be_nil
  end

  it "has no origin for a plain visit" do
    get signup_path, headers: headers

    expect(sign_up.signup_visit).to have_attributes(origin: nil)
  end

  it "ignores a visit after the signup, such as a click in one of our emails" do
    user = create(:user, :verified)
    Ahoy::Visit.create!(user:, visit_token: SecureRandom.uuid, started_at: 1.hour.from_now, utm_source: "user_mailer")

    expect(user.signup_visit).to be_nil
  end

  it "does not take the visit from the member who already has it" do
    other = create(:user, :verified)
    get signup_path, headers: headers
    Ahoy::Visit.last.update!(user: other)

    expect(sign_up.signup_visit).to be_nil
  end

  describe "for an admin" do
    before { sign_in_via_magic_link(create(:user, :admin, :verified)) }

    it "shows the origin" do
      member = create(:user, :verified)
      Ahoy::Visit.create!(user: member, visit_token: SecureRandom.uuid, started_at: member.created_at - 5.minutes, utm_source: "boston-hacks")

      get admin_user_path(member)

      expect(response.body).to include("Signed up from", "source: boston-hacks")
    end

    it "shows no row without one" do
      get admin_user_path(create(:user, :verified))

      expect(response.body).not_to include("Signed up from")
    end
  end
end
