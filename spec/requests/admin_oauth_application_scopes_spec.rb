# frozen_string_literal: true

require "rails_helper"

# The `introspect` scope lets an app read the app tokens of other apps, so only
# a superadmin may add or remove it. Any admin may change the other scopes (see OauthApplicationPolicy).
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

    it "can allow the quilt, stash and directory scopes" do
      update_scopes("profile quilt stash directory")

      expect(response).to redirect_to(admin_oauth_application_path(application))
      expect(application.reload.scopes.to_a).to contain_exactly("profile", "quilt", "stash", "directory")
    end

    it "can't allow the introspect scope, but saves the scopes that are theirs to change" do
      update_scopes("profile email introspect")

      expect(response).to redirect_to(admin_oauth_application_path(application))
      expect(flash[:notice]).to include("not yours to change: introspect.")
      expect(application.reload.scopes.to_a).to contain_exactly("profile", "email")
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
      expect(chips).not_to include("introspect")
    end

    it "can't remove the introspect scope" do
      application.update!(scopes: "profile introspect")

      update_scopes("email")

      expect(flash[:notice]).to include("not yours to change: introspect.")
      expect(application.reload.scopes.to_a).to contain_exactly("email", "introspect")
    end

    it "can change other scopes of an app that has the introspect scope" do
      application.update!(scopes: "profile introspect")

      update_scopes("profile email introspect")

      expect(application.reload.scopes.to_a).to contain_exactly("profile", "email", "introspect")
    end

    it "can't create an app with the introspect scope among others" do
      expect { create_app("profile introspect") }.to change(Doorkeeper::Application, :count).by(1)
      expect(Doorkeeper::Application.find_by!(name: "New").scopes.to_a).to eq(["profile"])
      expect(response.body).to include("not yours to change: introspect.")
    end

    it "can't create an app with only the introspect scope" do
      expect { create_app("introspect") }.not_to change(Doorkeeper::Application, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  context "when signed in as a superadmin" do
    before { sign_in_via_magic_link(superadmin) }

    it "can allow and remove the introspect scope" do
      update_scopes("profile introspect")
      expect(application.reload.scopes.to_a).to contain_exactly("profile", "introspect")

      update_scopes("profile")
      expect(application.reload.scopes.to_a).to eq(["profile"])
    end

    it "can't add or remove a scope that only the console may change" do
      stub_const("OauthAppScopes::CONSOLE_ONLY", %w[stash])
      update_scopes("profile stash")
      expect(application.reload.scopes.to_a).to eq(["profile"])

      application.update!(scopes: "profile stash")
      update_scopes("email")
      expect(application.reload.scopes.to_a).to contain_exactly("email", "stash")
    end

    it "can create an app with the introspect scope" do
      expect { create_app("introspect") }.to change(Doorkeeper::Application, :count).by(1)
    end
  end
end
