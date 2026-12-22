# frozen_string_literal: true

require "rails_helper"

RSpec.describe OauthApplicationTrust do
  def build_app(**attributes)
    Doorkeeper::Application.new(name: "Kite", redirect_uri: "https://kite.example.com/cb", scopes: "openid profile email",
                                trust_level: "third_party", **attributes)
  end

  it "makes an app internal by default" do
    expect(Doorkeeper::Application.new).not_to be_third_party
  end

  it "lets a third-party app have every scope of the third-party list" do
    expect(build_app(scopes: OauthAppScopes::THIRD_PARTY.join(" "))).to be_valid
  end

  # Every other scope of the server, so a new one is closed by default.
  (Doorkeeper.config.scopes.to_a.map(&:to_s) - %w[openid profile email basic_info slack groups roles]).each do |scope|
    it "refuses the #{scope} scope on a third-party app" do
      application = build_app(scopes: "profile #{scope}")

      expect(application).not_to be_valid
      expect(application.errors[:scopes].sole).to include(scope)
    end
  end

  it "refuses an empty scopes field, which Doorkeeper checks against every server scope" do
    expect(build_app(scopes: "")).not_to be_valid
  end

  it "does not limit an internal app" do
    expect(build_app(trust_level: "internal", scopes: "profile admin directory")).to be_valid
    expect(build_app(trust_level: "internal", scopes: "")).to be_valid
  end

  it "refuses an unknown trust level, and limits its scopes" do
    application = build_app(trust_level: "partner", scopes: "admin")

    expect(application).not_to be_valid
    expect(application.errors.attribute_names).to include(:trust_level, :scopes)
  end

  ["https://kite.example.com/cb", "http://localhost:3000/cb", "http://127.0.0.1:8080/cb", "http://[::1]:8080/cb",
   "com.example.kite:/callback", "com.example.kite://callback"].each do |uri|
    it "accepts the redirect URI #{uri}" do
      expect(build_app(redirect_uri: uri)).to be_valid
    end
  end

  ["http://kite.example.com/cb", "http://localhost.example.com/cb", "javascript:alert(1)", "data:text/html,hi", "kite://callback",
   "urn:ietf:wg:oauth:2.0:oob", "https:///cb", "https://a;b.example/cb", "https://*.example.com/cb", "not a uri"].each do |uri|
    it "refuses the redirect URI #{uri}" do
      expect(build_app(redirect_uri: uri)).not_to be_valid
    end
  end

  it "checks every line of the redirect URIs" do
    expect(build_app(redirect_uri: "https://kite.example.com/cb\nhttp://kite.example.com/cb")).not_to be_valid
  end

  it "still refuses http on a public host for an internal app" do
    expect(build_app(trust_level: "internal", redirect_uri: "http://kite.example.com/cb")).not_to be_valid
  end
end
