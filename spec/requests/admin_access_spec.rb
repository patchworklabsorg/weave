# frozen_string_literal: true

require "rails_helper"

# /admin is guarded by AdminConstraint at the routing layer, which is all that
# stands in front of the engines mounted there (Blazer, Flipper, Mission
# Control, Audits1984). It used to trust session[:user_id] and check only the
# lock, so a signed-out or expired admin cookie, or a suspended admin, still got
# through.
RSpec.describe "Admin access with a session that is no longer valid", type: :request do
  let(:admin) { create(:user, :admin, :verified) }

  before { sign_in_via_magic_link(admin) }

  describe "the /admin namespace" do
    it "lets a signed-in admin in" do
      get "/admin"

      expect(response).to have_http_status(:ok)
    end

    it "turns away an admin whose session was signed out" do
      admin.user_sessions.update_all(signed_out_at: Time.current) # rubocop:disable Rails/SkipsModelValidations

      get "/admin"

      expect(response).to redirect_to("/login")
    end

    it "turns away an admin whose session expired" do
      admin.user_sessions.update_all(expiration_at: 1.hour.ago) # rubocop:disable Rails/SkipsModelValidations

      get "/admin"

      expect(response).to redirect_to("/login")
    end

    it "turns away a suspended admin" do
      admin.suspend!

      get "/admin"

      expect(response).to redirect_to("/login")
    end

    it "keeps a signed-out admin away from the mounted engines" do
      get "/admin/flipper"
      expect(response).to have_http_status(:ok).or have_http_status(:found)
      expect(response.location.to_s).not_to include("/login")

      admin.user_sessions.update_all(signed_out_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
      get "/admin/flipper"

      expect(response).to redirect_to("/login")
    end
  end

  describe "Blazer (/admin/blazer), which runs SQL on the whole database" do
    it "turns away an admin who is not a superadmin, on every path" do
      get "/admin/blazer"
      expect(response).to redirect_to("/login")

      get "/admin/blazer/queries/new"
      expect(response).to redirect_to("/login")

      expect { post "/admin/blazer/queries/run", params: { statement: "SELECT 1", data_source: "main" } }
        .not_to change(Blazer::Audit, :count)
      expect(response).to have_http_status(:not_found)

      get "/admin"
      expect(response.body).not_to include("/admin/blazer")
    end

    it "lets superadmins and owners in" do
      %w[superadmin owner].each do |role|
        admin.update!(role: role)

        get "/admin/blazer"
        expect(response).to have_http_status(:ok)

        get "/admin"
        expect(response.body).to include("/admin/blazer")
      end
    end
  end

  # Apps are managed only at /admin/oauth_applications, which has the
  # superadmin checks.
  describe "Doorkeeper's application admin (/oauth/applications)" do
    let!(:application) do
      Doorkeeper::Application.create!(name: "Quilt", redirect_uri: "https://quilt.example.com/cb", scopes: "profile")
    end

    it "does not exist, even for an admin" do
      attributes = { doorkeeper_application: { name: "New", redirect_uri: "https://new.example.com/cb", scopes: "profile" } }

      get "/oauth/applications"
      expect(response).to have_http_status(:not_found)

      expect { post "/oauth/applications", params: attributes }.not_to change(Doorkeeper::Application, :count)
      expect(response).to have_http_status(:not_found)

      patch "/oauth/applications/#{application.id}", params: attributes
      expect(response).to have_http_status(:not_found)
      expect(application.reload.name).to eq("Quilt")
    end
  end
end
