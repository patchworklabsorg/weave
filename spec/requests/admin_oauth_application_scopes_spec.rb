# frozen_string_literal: true

require "rails_helper"

# The `introspect` scope lets an app read the app tokens of other apps, and
# `slack_lookup` gives it the Slack ID of users who may not use it. Only a
# superadmin may add or remove them. Any admin may change the other scopes (see
# Admin::OauthApplicationPolicy).
RSpec.describe "Admin OAuth application scopes", type: :request do
  let(:admin) { create(:user, :admin, :verified) }
  let(:superadmin) { create(:user, :superadmin, :verified) }
  let(:application) do
    Doorkeeper::Application.create!(name: "Quilt", redirect_uri: "https://quilt.example.com/cb", scopes: "profile")
  end

  def update_scopes(scopes)
    patch admin_oauth_application_path(application), params: { doorkeeper_application: { scopes: scopes } }
  end

  def create_app(scopes)
    post admin_oauth_applications_path, params: {
      doorkeeper_application: { name: "New", redirect_uri: "https://new.example.com/cb", scopes: scopes }
    }
  end

  context "when signed in as a plain admin" do
    before { sign_in_via_magic_link(admin) }

    it "gets profile and email filled in on the form for a new app" do
      get new_admin_oauth_application_path

      field = Nokogiri::HTML(response.body).at_css("input[name='doorkeeper_application[scopes]']")
      expect(field["value"]).to eq("profile email")
    end

    it "keeps what they typed when a new app is refused" do
      post admin_oauth_applications_path, params: {
        doorkeeper_application: { name: "", redirect_uri: "https://new.example.com/cb", scopes: "", confidential: "0" }
      }

      form = Nokogiri::HTML(response.body)
      expect(form.at_css("input[name='doorkeeper_application[scopes]']")["value"]).to be_blank
      expect(form.at_css("input[type=checkbox][name='doorkeeper_application[confidential]']")["checked"]).to be_nil
    end

    it "can allow the quilt, stash and directory scopes" do
      update_scopes("profile quilt stash directory")

      expect(response).to redirect_to(admin_oauth_application_path(application))
      expect(application.reload.scopes.to_a).to contain_exactly("profile", "quilt", "stash", "directory")
    end

    %w[introspect slack_lookup].each do |scope|
      it "can't allow the #{scope} scope, but saves the scopes that are theirs to change" do
        update_scopes("profile email #{scope}")

        expect(response).to redirect_to(admin_oauth_application_path(application))
        expect(flash[:notice]).to include("not yours to change: #{scope}.")
        expect(application.reload.scopes.to_a).to contain_exactly("profile", "email")
      end
    end

    it "can remove an unknown scope that the app already has" do
      application.update!(scopes: "profile emial")
      update_scopes("profile")

      expect(application.reload.scopes.to_a).to eq(["profile"])
      expect(flash[:notice]).to eq("The OAuth application was updated.")
    end

    it "names an unknown scope and does not save it" do
      update_scopes("profile emial")

      expect(flash[:notice]).to include("emial")
      expect(application.reload.scopes.to_a).to eq(["profile"])
    end

    # An empty scopes field would allow every user scope.
    it "refuses a form whose scopes are all refused" do
      update_scopes("introspect emial")

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("introspect and emial")
      field = Nokogiri::HTML(response.body).at_css("#doorkeeper_application_scopes")
      expect(field["value"]).to eq("introspect emial")
      expect(application.reload.scopes.to_a).to eq(["profile"])
    end

    it "leaves the scopes alone when the form has no scopes field" do
      application.update!(scopes: "profile introspect")
      patch admin_oauth_application_path(application), params: { doorkeeper_application: { name: "Quilt 2" } }

      expect(application.reload.name).to eq("Quilt 2")
      expect(flash[:notice]).to eq("The OAuth application was updated.")
      expect(application.scopes.to_a).to contain_exactly("profile", "introspect")
    end

    it "lists on the edit page only the scopes that are theirs to change" do
      get edit_admin_oauth_application_path(application)

      chips = Nokogiri::HTML(response.body).css("code.code-chip").map(&:text)
      expect(chips).to include("directory", "admin")
      expect(chips & %w[introspect slack_lookup]).to be_empty
    end

    %w[introspect slack_lookup].each do |scope|
      it "can't remove the #{scope} scope" do
        application.update!(scopes: "profile #{scope}")

        update_scopes("email")

        expect(flash[:notice]).to include("not yours to change: #{scope}.")
        expect(application.reload.scopes.to_a).to contain_exactly("email", scope)
      end

      it "can change other scopes of an app that has the #{scope} scope" do
        application.update!(scopes: "profile #{scope}")

        update_scopes("profile email #{scope}")

        expect(application.reload.scopes.to_a).to contain_exactly("profile", "email", scope)
      end

      it "can't create an app with the #{scope} scope among others" do
        expect { create_app("profile #{scope}") }.to change(Doorkeeper::Application, :count).by(1)
        expect(Doorkeeper::Application.find_by!(name: "New").scopes.to_a).to eq(["profile"])
        expect(response.body).to include("not yours to change: #{scope}.")
      end

      it "can't create an app with only the #{scope} scope" do
        expect { create_app(scope) }.not_to change(Doorkeeper::Application, :count)
        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  context "when signed in as a superadmin" do
    before { sign_in_via_magic_link(superadmin) }

    %w[introspect slack_lookup].each do |scope|
      it "can allow and remove the #{scope} scope" do
        update_scopes("profile #{scope}")
        expect(application.reload.scopes.to_a).to contain_exactly("profile", scope)

        update_scopes("profile")
        expect(application.reload.scopes.to_a).to eq(["profile"])
      end
    end

    it "can't add or remove a scope that only the console may change" do
      stub_const("OauthAppScopes::CONSOLE_ONLY", %w[stash])
      update_scopes("profile stash")
      expect(application.reload.scopes.to_a).to eq(["profile"])

      application.update!(scopes: "profile stash")
      update_scopes("email")
      expect(application.reload.scopes.to_a).to contain_exactly("email", "stash")
    end

    %w[introspect slack_lookup].each do |scope|
      it "can create an app with the #{scope} scope" do
        expect { create_app(scope) }.to change(Doorkeeper::Application, :count).by(1)
      end
    end
  end
end
