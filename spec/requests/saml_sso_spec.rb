# frozen_string_literal: true

require "rails_helper"

RSpec.describe "SAML sign-in", type: :request do
  let(:member) { create(:user, :verified, :accepted_code_of_conduct, first_name: "Ada", email: "ada@example.com") }
  let(:service_provider) { create(:saml_service_provider, attribute_keys: %w[email]) }
  let(:application) { service_provider.application }

  before { Flipper.enable_actor(:saml_idp, member) }

  # The app sends the browser to Weave. Returns the path of the resume page.
  def start(binding: :redirect, **)
    params = saml_params(service_provider, binding:, **)
    binding == :post ? post(saml_sso_path, params:) : get(saml_sso_path, params:)
    response.location&.delete_prefix("http://www.example.com")
  end

  def form = response.parsed_body.at_css("form#saml-response")

  def saml_xml = Base64.decode64(form.at_css("[name=SAMLResponse]")["value"])

  def saml_response = parse_saml_response(form.at_css("[name=SAMLResponse]")["value"], service_provider, request_id: saml_request_id)

  def saml_status = saml_xml.scan(/status:(\w+)/).flatten.last

  describe "the entry" do
    %i[redirect post].each do |binding|
      it "stores a request from the #{binding} binding and writes no cookie" do
        path = start(binding:, relay_state: "state-1")

        expect(response).to have_http_status(:see_other)
        expect(path).to eq(saml_sso_resume_path(handle: SamlRequest.sole.handle))
        expect(response.headers["Set-Cookie"]).to be_blank
        expect(SamlRequest.sole).to have_attributes(request_id: saml_request_id, relay_state: "state-1")
      end

      it "leaves the session of a signed-in member alone (#{binding})" do
        sign_in_via_magic_link(member)

        path = start(binding:)
        expect(response.headers["Set-Cookie"]).to be_blank

        get path
        expect(saml_response.is_valid?).to be(true)
      end
    end

    it "shows an error and stores nothing for a request it refuses" do
      start(sp_entity_id: "https://other.example.com")

      expect(response).to have_http_status(:bad_request)
      expect(CGI.unescapeHTML(response.body)).to include(I18n.t("saml.errors.unknown_issuer"))
      expect(response.headers["Set-Cookie"]).to be_blank
      expect(SamlRequest.count).to eq(0)
    end

    it "accepts the POST without a CSRF token" do
      forgery_protection = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true
      start(binding: :post)

      expect(response).to have_http_status(:see_other)
    ensure
      ActionController::Base.allow_forgery_protection = forgery_protection
    end
  end

  describe "a signed-in member" do
    before { sign_in_via_magic_link(member) }

    it "is signed in to the app, with only the selected attributes", :aggregate_failures do
      get start(relay_state: "state <1>")

      expect(response).to have_http_status(:ok)
      expect(form["action"]).to eq(service_provider.acs_url)
      expect(form.at_css("[name=RelayState]")["value"]).to eq("state <1>")
      expect(form.at_css("[name=authenticity_token]")).to be_nil
      expect(saml_response.is_valid?).to be(true), saml_response.errors.to_sentence
      expect(saml_response.nameid).to eq(member.p_id)
      expect(saml_response.attributes.to_h).to eq("urn:oid:0.9.2342.19200300.100.1.3" => ["ada@example.com"])
      expect(SamlSignIn.sole).to have_attributes(user: member, saml_service_provider: service_provider, result: "success",
                                                 reason: "open", request_id: saml_request_id)
    end

    it "sends no RelayState when the app sent none" do
      get start

      expect(form.at_css("[name=RelayState]")).to be_nil
    end

    it "gets a page that is not cached and can post to the app" do
      get start

      expect(response.headers["Cache-Control"]).to include("no-store")
      expect(response.headers["Content-Security-Policy"]).to match(/form-action 'self' https:(;|\z)/)
      nonce = response.headers["Content-Security-Policy"][/'nonce-([^']+)'/, 1]
      expect(response.parsed_body.css("script[nonce='#{nonce}']").map(&:text)).to include(/submit\(\)/)
    end

    it "gets one answer for each request" do
      path = start
      get path
      get path

      expect(response).to have_http_status(:not_found)
      expect(form).to be_nil
      expect(SamlSignIn.count).to eq(1)
    end

    it "gets no answer after the request expires" do
      path = start

      travel_to(36.minutes.from_now) { get path }

      expect(response).to have_http_status(:not_found)
    end

    it "gets no answer for an unknown handle" do
      [{ handle: "x" }, { handle: ["x"] }, {}].each do |params|
        get saml_sso_resume_path, params: params

        expect(response).to have_http_status(:not_found)
      end
    end

    it "gets no answer when the app was disabled after the request" do
      path = start
      service_provider.update!(enabled: false)
      get path

      expect(response).to have_http_status(:not_found)
      expect(SamlSignIn.count).to eq(0)
    end

    it "gets no answer when the flag is off for them" do
      Flipper.disable_actor(:saml_idp, member)
      get start

      expect(response).to have_http_status(:not_found)
      expect(SamlSignIn.count).to eq(0)
    end

    # Turbo follows the redirect of the sign-in form with fetch, and would put
    # the page in a document whose CSP blocks the post.
    it "reloads instead of answering a fetch, and keeps the request" do
      path = start
      get path, headers: { "Sec-Fetch-Dest" => "empty" }

      expect(response.parsed_body.at_css("meta[name='turbo-visit-control']")["content"]).to eq("reload")
      expect(form).to be_nil

      get path, headers: { "Sec-Fetch-Dest" => "document" }
      expect(saml_response.is_valid?).to be(true)
    end

    it "can't be forced to sign in again yet" do
      get start(force_authn: true)

      expect(saml_status).to eq("RequestUnsupported")
      expect(SamlSignIn.sole).to have_attributes(result: "unsupported", reason: "force_authn")
    end

    it "is signed in by a passive request" do
      get start(passive: true)

      expect(saml_response.is_valid?).to be(true)
    end
  end

  describe "a refused member" do
    {
      no_grant: ->(_, app) { app.update!(access_policy: "restricted") },
      code_of_conduct: ->(user, _) { user.update!(slack_coc_accepted_at: nil) },
      guardian_consent: ->(user, _) { user.update!(birthday: 15.years.ago.to_date) },
      under_minimum_age: ->(user, _) { user.update_columns(birthday: 12.years.ago.to_date) }, # rubocop:disable Rails/SkipsModelValidations
      verification: ->(_, app) { app.update!(requires_verification: true) },
      email_domain: ->(_, app) { app.update!(email_domains: ["patchwork.example"]) }
    }.each do |reason, setup|
      it "gives the app a signed refusal and logs #{reason}" do
        instance_exec(member, application, &setup)
        sign_in_via_magic_link(member)
        get start

        expect(saml_status).to eq("RequestDenied")
        expect(signed_by_weave?(saml_xml)).to be(true)
        expect(saml_xml).not_to include("Assertion>", member.p_id, reason.to_s)
        expect(form["action"]).to eq(service_provider.acs_url)
        expect(SamlSignIn.sole).to have_attributes(result: "refused", reason: reason.to_s)
      end
    end
  end

  describe "a visitor who is not signed in" do
    it "signs in first, then comes back to the request" do
      path = start(binding: :post)
      get path
      expect(response).to redirect_to("/login")

      sign_in_via_magic_link(member)
      expect(response).to redirect_to(path)

      follow_redirect!
      expect(saml_response.nameid).to eq(member.p_id)
    end

    it "comes back to the SAML request, not to an older OAuth sign-in" do
      oauth_app = Doorkeeper::Application.create!(name: "Old app", redirect_uri: "https://old.example.com/callback", scopes: "openid")
      get oauth_authorization_path, params: { client_id: oauth_app.uid, response_type: "code", scope: "openid",
                                              redirect_uri: oauth_app.redirect_uri
}
      expect(session[:oauth_return_to]).to start_with("/oauth/authorize")

      path = start
      get path
      sign_in_via_magic_link(member)

      expect(response).to redirect_to(path)
    end

    it "gives a passive request an error page while the flag is not on for everyone" do
      get start(passive: true)

      expect(response).to have_http_status(:not_found)
      expect(form).to be_nil
    end

    it "gives a passive request NoPassive, with no page and no log row" do
      Flipper.enable(:saml_idp)
      get start(passive: true)

      expect(saml_status).to eq("NoPassive")
      expect(signed_by_weave?(saml_xml)).to be(true)
      expect(SamlSignIn.count).to eq(0)
    end
  end

  it "asks an unverified member to confirm the email address first" do
    sign_in_via_magic_link(member)
    member.reload.update!(email_confirmed_at: nil)
    get start

    expect(response).to redirect_to(email_confirmation_path)
    expect(SamlRequest.count).to eq(1)

    get start(passive: true)
    expect(saml_status).to eq("NoPassive")
    expect(SamlSignIn.sole).to have_attributes(user: member, result: "refused", reason: "email_unverified")
  end

  it "sends an admin to the two-factor setup first" do
    member.update!(role: :admin)
    sign_in_via_magic_link(member, two_factor: false)
    path = start
    get path

    expect(response).to redirect_to(two_factor_path)
    expect(session[ReturnAfterSignIn::SESSION_KEY]).to eq(path)

    get start(passive: true)
    expect(saml_status).to eq("NoPassive")
    expect(SamlSignIn.sole).to have_attributes(result: "refused", reason: "two_factor_missing")
  end

  it "never answers for a member whom an admin impersonates" do
    sign_in_via_magic_link(create(:user, :owner, :verified))
    member.update!(email_confirmed_at: nil)
    post impersonate_admin_user_path(member)

    [{}, { passive: true }].each do |options|
      get start(**options)

      expect(response).to have_http_status(:forbidden)
      expect(form).to be_nil
    end
    expect(SamlSignIn.count).to eq(0)
  end

  describe "a member without a birthday" do
    before do
      member.update_columns(birthday: nil) # rubocop:disable Rails/SkipsModelValidations
      sign_in_via_magic_link(member)
    end

    it "adds it, then comes back to the request" do
      path = start
      get path
      expect(response).to redirect_to(slack_onboarding_path)

      post birthday_path, params: { birthday: "1990-05-01" }
      expect(response).to redirect_to(path)

      follow_redirect!
      expect(saml_response.is_valid?).to be(true)
    end

    it "gives a passive request NoPassive" do
      get start(passive: true)

      expect(saml_status).to eq("NoPassive")
      expect(SamlSignIn.sole).to have_attributes(result: "refused", reason: "birthday_missing")
    end
  end

  it "limits the requests from one address" do
    21.times { get saml_sso_path }

    expect(response).to have_http_status(:too_many_requests)
  end
end
