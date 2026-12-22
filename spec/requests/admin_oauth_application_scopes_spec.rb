# frozen_string_literal: true

require "rails_helper"

# The `introspect` scope lets an app read the app tokens of other apps, and
# `slack_lookup` gives it the Slack ID of users who may not use it. Only a
# superadmin may add or remove them. Any admin may change the other scopes.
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

    %w[introspect slack_lookup].each do |scope|
      it "can't allow the #{scope} scope" do
        update_scopes("profile #{scope}")

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Only a superadmin can add or remove the #{scope} scope.")
        expect(application.reload.scopes.to_a).to eq(["profile"])
      end

      it "can't remove the #{scope} scope" do
        application.update!(scopes: "profile #{scope}")

        update_scopes("profile")

        expect(response).to have_http_status(:unprocessable_content)
        expect(application.reload.scopes.to_a).to contain_exactly("profile", scope)
      end

      it "can change other scopes of an app that has the #{scope} scope" do
        application.update!(scopes: "profile #{scope}")

        update_scopes("profile email #{scope}")

        expect(application.reload.scopes.to_a).to contain_exactly("profile", "email", scope)
      end

      it "can't create an app with the #{scope} scope" do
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

      it "can create an app with the #{scope} scope" do
        expect { create_app(scope) }.to change(Doorkeeper::Application, :count).by(1)
      end
    end
  end
end
