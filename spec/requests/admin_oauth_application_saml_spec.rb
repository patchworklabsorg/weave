# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin SAML applications", type: :request do
  let(:admin) { create(:user, :admin, :verified) }
  let(:superadmin) { create(:user, :superadmin, :verified) }
  let(:service_provider) { create(:saml_service_provider, attribute_keys: %w[email]) }
  let(:application) { service_provider.application }
  let(:metadata) do
    <<~XML
      <EntityDescriptor xmlns="urn:oasis:names:tc:SAML:2.0:metadata" entityID="https://hr.example.com/saml">
        <SPSSODescriptor protocolSupportEnumeration="urn:oasis:names:tc:SAML:2.0:protocol">
          <AssertionConsumerService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST" Location="https://hr.example.com/acs" index="0"/>
        </SPSSODescriptor>
      </EntityDescriptor>
    XML
  end

  def create_saml(**saml)
    post admin_oauth_applications_path, params: {
      protocol: "saml",
      doorkeeper_application: {
        name: "HR", redirect_uri: "https://hr.example.com/cb", scopes: "profile",
        saml_service_provider_attributes: { entity_id: "https://hr.example.com/saml", acs_url: "https://hr.example.com/acs",
                                            enabled: "1", attribute_keys: ["", "email", "groups"], **saml
}
      }
    }
  end

  context "when a superadmin has the flag" do
    before do
      Flipper.enable_actor(:saml_idp, superadmin)
      sign_in_via_magic_link(superadmin)
    end

    it "offers the SAML protocol on the new page" do
      get new_admin_oauth_application_path
      expect(response.body).to include(new_admin_oauth_application_path(params: { protocol: "saml" }))

      get new_admin_oauth_application_path(params: { protocol: "saml" })
      expect(response.body).to include("Entity ID", "ACS URL")
      expect(response.body).not_to include("Redirect URIs")
    end

    it "creates a restricted app without the OAuth fields" do
      expect { create_saml }.to change(SamlServiceProvider, :count).by(1)

      created = Doorkeeper::Application.order(:id).last
      expect(created).to have_attributes(access_policy: "restricted", redirect_uri: nil, confidential: true)
      expect(created.scopes.to_a).to be_empty
      expect(created.saml_service_provider).to have_attributes(entity_id: "https://hr.example.com/saml", enabled: true,
                                                               attribute_keys: %w[email groups])
      expect(response).to redirect_to(admin_oauth_application_path(created))
    end

    it "shows the SAML settings, and no client ID or secret" do
      get admin_oauth_application_path(application)

      expect(response.body).to include(service_provider.acs_url, service_provider.entity_id)
      expect(response.body).not_to include(application.uid, "Client Secret", "Redirect URIs", "/oauth/token")
    end

    it "lists the last answers to the app, with the reason" do
      service_provider = create(:saml_service_provider)
      create(:saml_sign_in, service_provider_row(service_provider))
      create(:saml_sign_in, result: "success", user: create(:user, first_name: "Someone", last_name: "Else"))

      get admin_oauth_application_path(service_provider.application)

      rows = response.parsed_body.css("#saml-sign-ins tbody tr")
      expect(rows.sole.text).to include("Ada Lovelace", "Refused", "No grant")
    end

    def service_provider_row(saml_service_provider)
      { saml_service_provider:, result: "refused", reason: "no_grant", user: create(:user, first_name: "Ada", last_name: "Lovelace") }
    end

    it "names the fields in the errors" do
      expect { create_saml(entity_id: "", acs_url: "http://hr.example.com/acs") }.not_to change(Doorkeeper::Application, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(CGI.unescapeHTML(response.body)).to include("Entity ID can't be blank", "ACS URL must be an https URL")
    end

    it "fills the form from pasted metadata and saves nothing" do
      expect { post admin_oauth_applications_path, params: { protocol: "saml", import: "1", metadata_xml: metadata } }
        .not_to change(Doorkeeper::Application, :count)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('value="https://hr.example.com/saml"', 'value="https://hr.example.com/acs"')
    end

    it "fills the form from a metadata file" do
      file = Rack::Test::UploadedFile.new(StringIO.new(metadata), "application/xml", original_filename: "sp.xml")
      post admin_oauth_applications_path, params: { protocol: "saml", import: "1", metadata_file: file }

      expect(response.body).to include('value="https://hr.example.com/acs"')
    end

    it "says why it can't read the metadata" do
      post admin_oauth_applications_path, params: { protocol: "saml", import: "1", metadata_xml: "<nope" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(CGI.unescapeHTML(response.body)).to include("Weave can't read this metadata")
    end

    it "changes the SAML settings, and never the protocol" do
      patch admin_oauth_application_path(application), params: {
        doorkeeper_application: { name: "Payroll 2", redirect_uri: "https://x.example.com/cb", scopes: "profile", confidential: "0",
                                  saml_service_provider_attributes: { enabled: "0", attribute_keys: [""] }
}
      }

      expect(application.reload).to have_attributes(name: "Payroll 2", redirect_uri: nil, confidential: true)
      expect(service_provider.reload).to have_attributes(enabled: false, attribute_keys: [])
      expect(SamlServiceProvider.count).to eq(1)
    end

    it "does not turn an OAuth app into a SAML app" do
      oauth_app = Doorkeeper::Application.create!(name: "Krater", redirect_uri: "https://krater.example.com/cb")

      patch admin_oauth_application_path(oauth_app), params: {
        doorkeeper_application: { name: "Krater",
                                  saml_service_provider_attributes: { entity_id: "x", acs_url: "https://x.example.com" }
}
      }

      expect(oauth_app.reload).not_to be_saml
    end

    it "refuses to make a client secret" do
      expect { patch regenerate_secret_admin_oauth_application_path(application) }.not_to(change { application.reload.secret })

      expect(flash[:alert]).to eq("A SAML app has no client secret.")
    end

    it "lists the apps of one protocol" do
      create(:saml_service_provider, name: "Travel")
      service_provider
      Doorkeeper::Application.create!(name: "Krater", redirect_uri: "https://krater.example.com/cb")

      get admin_oauth_applications_path(params: { protocol: "saml" })
      expect(response.body).to include("Payroll", "Travel")
      expect(page_without_command_bar).not_to include("Krater")
      # The search keeps the filter.
      expect(response.body).to include('<input type="hidden" name="protocol" value="saml"')

      get admin_oauth_applications_path(params: { protocol: "oauth" })
      expect(response.body).to include("Krater")
      expect(response.body).not_to include("Payroll")
    end
  end

  context "when a superadmin does not have the flag" do
    before { sign_in_via_magic_link(superadmin) }

    it "can't add a SAML app" do
      get new_admin_oauth_application_path
      expect(response.body).not_to include("protocol=saml")

      expect { create_saml }.not_to change(Doorkeeper::Application, :count)
      expect(response).to redirect_to(new_admin_oauth_application_path)
    end

    it "can still disable an app that exists" do
      get edit_admin_oauth_application_path(application)
      expect(response.body).to include("Entity ID")

      patch admin_oauth_application_path(application),
            params: { doorkeeper_application: { saml_service_provider_attributes: { enabled: "0" } } }
      expect(service_provider.reload).not_to be_enabled
    end
  end

  context "when a plain admin has the flag" do
    before do
      Flipper.enable_actor(:saml_idp, admin)
      sign_in_via_magic_link(admin)
    end

    it "can't add a SAML app or import metadata" do
      expect { create_saml }.not_to change(Doorkeeper::Application, :count)
      expect(response).to redirect_to(new_admin_oauth_application_path)

      get new_admin_oauth_application_path(params: { protocol: "saml" })
      expect(response).to redirect_to(new_admin_oauth_application_path)
    end

    it "can't change the SAML settings, but can change the name" do
      patch admin_oauth_application_path(application), params: {
        doorkeeper_application: { name: "Changed", saml_service_provider_attributes: { acs_url: "https://evil.example.com/acs" } }
      }
      expect(service_provider.reload.acs_url).not_to include("evil")
      expect(application.reload.name).to eq("Payroll")

      get edit_admin_oauth_application_path(application)
      expect(response.body).not_to include("ACS URL")

      patch admin_oauth_application_path(application), params: { doorkeeper_application: { name: "Changed" } }
      expect(application.reload.name).to eq("Changed")
    end
  end
end
