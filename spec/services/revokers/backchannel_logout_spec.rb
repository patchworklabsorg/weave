# frozen_string_literal: true

require "rails_helper"

RSpec.describe Revokers::BackchannelLogout, type: :request do
  let(:sign_in) { create(:app_sign_in) }
  let(:revoker) { create(:application_revoker, application: sign_in.application, adapter: "backchannel_logout") }
  let(:call) do
    revoker
    RevokerCall.start(sign_in, reason: "access_removed")
  end

  # Checks the token as an app does: with the public keys from the JWKS.
  def decode(request)
    get oauth_discovery_keys_path
    token = Rack::Utils.parse_query(request[:body]).fetch("logout_token")
    JWT.decode(token, nil, true, algorithms: ["RS256"], jwks: JWT::JWK::Set.new(response.parsed_body))
  end

  it "sends a logout token that the published keys verify" do
    request = described_class.request(call)
    claims, header = decode(request)

    expect(request[:headers]).to eq("Content-Type" => "application/x-www-form-urlencoded")
    expect(header).to include("typ" => "logout+jwt", "alg" => "RS256")
    expect(claims).to include("iss" => Doorkeeper::OpenidConnect.resolve_issuer, "aud" => sign_in.application.uid,
                              "sub" => sign_in.user.p_id, "events" => { described_class::EVENT => {} })
    expect(claims["exp"] - claims["iat"]).to eq(120)
    # The specification forbids a nonce, so that nobody takes it for an ID token.
    expect(claims.keys).to match_array(%w[iss aud sub iat exp jti events])
  end

  it "gives each attempt its own jti" do
    ids = Array.new(2) { decode(described_class.request(call)).first["jti"] }

    expect(ids.uniq.size).to eq(2)
  end

  it "needs no secret" do
    expect(revoker.secret).to be_nil
  end
end
