# frozen_string_literal: true

require "rails_helper"

# End-to-end coverage of the OpenID Connect provider: a real authorization_code
# + PKCE flow, a real RS256 id_token verified against the real JWKS endpoint,
# and the userinfo endpoint. Nothing here is stubbed, because the bug this
# suite exists to prevent was precisely a gap between what we claimed to do and
# what we actually did.
RSpec.describe "OpenID Connect", type: :request do
  let(:user) { create(:user, :verified, :accepted_code_of_conduct, phone_number: "+18025550123") }

  # Public (non-confidential) client, so `force_pkce` applies and the token
  # exchange is authenticated by the code_verifier rather than a secret.
  let(:application) do
    Doorkeeper::Application.create!(
      name: "Test Client",
      redirect_uri: redirect_uri,
      scopes: "openid profile email phone admin slack groups roles verification residency age social patches",
      confidential: false
    )
  end

  let(:code_verifier) { SecureRandom.urlsafe_base64(64) }

  def redirect_uri
    "https://client.example.com/callback"
  end

  def code_challenge
    Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(code_verifier), padding: false)
  end

  def authorize!(scope:, **extra)
    post oauth_authorization_path, params: {
      client_id: application.uid,
      redirect_uri: redirect_uri,
      response_type: "code",
      scope: scope,
      code_challenge: code_challenge,
      code_challenge_method: "S256",
      **extra
    }

    expect(response).to have_http_status(:found)
    Rack::Utils.parse_query(URI.parse(response.location).query).fetch("code")
  end

  def exchange!(code, **overrides)
    post oauth_token_path, params: {
      grant_type: "authorization_code",
      code: code,
      redirect_uri: redirect_uri,
      client_id: application.uid,
      code_verifier: code_verifier
    }.merge(overrides)

    response.parsed_body
  end

  # Full happy path: returns the parsed token response.
  def obtain_tokens(scope:, **extra)
    sign_in_via_magic_link(user)
    exchange!(authorize!(scope: scope, **extra))
  end

  def jwks
    get oauth_discovery_keys_path
    JWT::JWK::Set.new(response.parsed_body.deep_symbolize_keys)
  end

  # Verifies signature, algorithm, issuer and audience against live config.
  def verify_id_token(id_token)
    JWT.decode(
      id_token, nil, true,
      algorithms: ["RS256"],
      jwks: jwks,
      iss: Doorkeeper::OpenidConnect.resolve_issuer,
      verify_iss: true,
      aud: application.uid,
      verify_aud: true
    )
  end

  describe "authorization_code + PKCE flow with scope=openid" do
    it "issues an id_token alongside the access token" do
      body = obtain_tokens(scope: "openid profile")

      expect(body).to include("access_token", "id_token", "refresh_token")
      expect(body["token_type"]).to eq("Bearer")
      expect(body["scope"]).to eq("openid profile")
    end

    # force_pkce is on, so a code cannot be redeemed by whoever intercepts it.
    it "rejects the exchange when the PKCE verifier is missing" do
      sign_in_via_magic_link(user)
      body = exchange!(authorize!(scope: "openid profile"), code_verifier: nil)

      expect(body).not_to include("id_token")
      expect(body["error"]).to eq("invalid_request")
      expect(body["error_description"]).to include("code_verifier")
    end

    it "rejects the exchange when the PKCE verifier is wrong" do
      sign_in_via_magic_link(user)
      body = exchange!(authorize!(scope: "openid profile"), code_verifier: SecureRandom.urlsafe_base64(64))

      expect(body).not_to include("id_token")
      expect(body["error"]).to eq("invalid_grant")
    end

    it "omits the id_token when the openid scope was not granted" do
      body = obtain_tokens(scope: "profile email")

      expect(body).to include("access_token")
      expect(body).not_to include("id_token")
    end
  end

  describe "the id_token" do
    subject(:decoded) { verify_id_token(obtain_tokens(scope: "openid profile email")["id_token"]) }

    # Plain methods rather than `let`s: `decoded` is already memoized, so these
    # are just projections of it.
    def claims = decoded.first
    def header = decoded.last

    it "is RS256-signed and verifies against the published JWKS" do
      expect(header["alg"]).to eq("RS256")
      expect(header["typ"]).to eq("JWT")
    end

    it "is signed with a key that the JWKS endpoint actually publishes" do
      expect(jwks.map(&:kid)).to include(header["kid"])
    end

    it "has a sub equal to the user's p_id, not the primary key" do
      expect(claims["sub"]).to eq(user.p_id)
      expect(claims["sub"]).to match(/\APWL\d[a-fA-F0-9]{9}\z/)
      expect(claims["sub"]).not_to eq(user.id.to_s)
    end

    it "carries the registered claims" do
      expect(claims["iss"]).to eq(Doorkeeper::OpenidConnect.resolve_issuer)
      expect(claims["aud"]).to eq(application.uid)
      expect(claims["exp"]).to be > claims["iat"]
    end

    it "reports auth_time from the user's live session" do
      expect(claims["auth_time"]).to eq(user.user_sessions.maximum(:created_at).to_i)
    end

    it "carries the granted scopes' claims and nothing else" do
      expect(claims).to include(
        "name"               => user.full_name,
        "given_name"         => user.first_name,
        "family_name"        => user.last_name,
        "preferred_username" => user.username,
        "email"              => user.email,
        "email_verified"     => true
      )
      expect(claims).not_to include("phone_number", "phone_number_verified", "admin", "slack_member", "slack_id", "groups", "roles")
      expect(claims).not_to include("age_band", "patches")
    end

    it "carries the patch roles when the patches scope is granted" do
      create(:patch, slug: "ganymede", name: "Project Ganymede")
      RoleGrants.grant!(user, "patch_lead", scope: "ganymede", reason: "spec")
      patch_claims = verify_id_token(obtain_tokens(scope: "openid patches")["id_token"]).first

      expect(patch_claims).to include("patches" => { "ganymede" => ["lead"] })
    end

    it "carries the Slack membership claims when the slack scope is granted" do
      user.update!(slack_id: "U0MEMBER", slack_membership: "member")
      slack_claims = verify_id_token(obtain_tokens(scope: "openid slack")["id_token"]).first

      expect(slack_claims).to include("slack_member" => true, "slack_id" => "U0MEMBER")
    end

    it "carries pronouns with the profile claims when they are set" do
      user.update!(pronouns: "they/them")

      expect(claims).to include("pronouns" => "they/them")
    end

    it "carries the age band, never the birthday, when the age scope is granted" do
      user.update!(birthday: 15.years.ago.to_date)
      create(:guardian_consent, :granted, user:)
      age_claims = verify_id_token(obtain_tokens(scope: "openid age")["id_token"]).first

      expect(age_claims).to include("age_band" => "13_17")
      expect(age_claims).not_to include("birthday", "slack_birthday", "acknowledged_over_13_at")
    end

    it "omits pronouns when they are not set" do
      expect(claims).not_to have_key("pronouns")
    end

    it "rejects a token whose signature does not match the JWKS" do
      id_token = obtain_tokens(scope: "openid profile")["id_token"]
      tampered = "#{id_token[0..-6]}AAAAA"

      expect { verify_id_token(tampered) }.to raise_error(JWT::DecodeError)
    end
  end

  # Users can keep a separate legal name for places that need it by law. It
  # must never reach a relying party, which would deadname them.
  describe "the basic_info scope" do
    before { application.update!(scopes: "openid basic_info") }

    it "gives the claims of the scopes it includes, in the id_token and at userinfo" do
      body = obtain_tokens(scope: "openid basic_info")
      id_token = verify_id_token(body["id_token"]).first
      get oauth_userinfo_path, headers: { "Authorization" => "Bearer #{body['access_token']}" }

      [id_token, response.parsed_body].each do |claims|
        expect(claims).to include("name" => user.full_name, "preferred_username" => user.username, "email" => user.email, "email_verified" => true)
        expect(claims).not_to include("phone_number", "admin")
      end
    end

    it "opens userinfo without openid, like profile does" do
      body = obtain_tokens(scope: "basic_info")
      get oauth_userinfo_path, headers: { "Authorization" => "Bearer #{body['access_token']}" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("sub" => user.p_id, "email" => user.email)
    end
  end

  describe "a user with a separate legal name" do
    before do
      user.update!(first_name: "John", last_name: "Doe", legal_first_name: "Jonathan", legal_last_name: "Dorian")
    end

    it "gets the preferred name in the id_token and no legal name" do
      claims = verify_id_token(obtain_tokens(scope: "openid profile")["id_token"]).first

      expect(claims).to include("name" => "John Doe", "given_name" => "John", "family_name" => "Doe")
      expect(claims.to_json).not_to include("Jonathan", "Dorian", "legal")
    end

    it "gets the preferred name from userinfo and no legal name" do
      token = obtain_tokens(scope: "openid profile").fetch("access_token")
      get oauth_userinfo_path, headers: { "Authorization" => "Bearer #{token}" }

      expect(response.parsed_body).to include("name" => "John Doe", "given_name" => "John", "family_name" => "Doe")
      expect(response.body).not_to include("Jonathan", "Dorian", "legal")
    end
  end

  describe "GET /oauth/userinfo" do
    def userinfo(scope:)
      token = obtain_tokens(scope: scope).fetch("access_token")
      get oauth_userinfo_path, headers: { "Authorization" => "Bearer #{token}" }
      response.parsed_body
    end

    it "returns the same sub as the id_token" do
      body = obtain_tokens(scope: "openid profile")
      claims = verify_id_token(body["id_token"]).first

      get oauth_userinfo_path, headers: { "Authorization" => "Bearer #{body['access_token']}" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["sub"]).to eq(claims["sub"]).and eq(user.p_id)
    end

    it "returns profile claims for the profile scope" do
      expect(userinfo(scope: "openid profile")).to include(
        "name"               => user.full_name,
        "given_name"         => user.first_name,
        "family_name"        => user.last_name,
        "preferred_username" => user.username,
        "updated_at"         => user.updated_at.to_i
      )
    end

    it "returns pronouns with the profile claims when they are set" do
      user.update!(pronouns: "they/them")

      expect(userinfo(scope: "openid profile")).to include("pronouns" => "they/them")
    end

    it "omits pronouns when they are not set" do
      expect(userinfo(scope: "openid profile")).not_to have_key("pronouns")
    end

    it "returns email claims for the email scope" do
      expect(userinfo(scope: "openid email")).to include(
        "email"          => user.email,
        "email_verified" => true
      )
    end

    it "returns phone claims for the phone scope, unverified" do
      expect(userinfo(scope: "openid phone")).to include(
        "phone_number"          => "+18025550123",
        "phone_number_verified" => false
      )
    end

    it "returns the admin claim for the admin scope" do
      user.update!(role: :admin)

      expect(userinfo(scope: "openid admin")).to include("admin" => true)
    end

    it "tells a user who hasn't finished joining Slack apart from a full member" do
      user.update!(slack_id: "U0GUEST")

      expect(userinfo(scope: "openid slack")).to include("slack_member" => false, "slack_id" => "U0GUEST")
    end

    it "reports full Slack members through the slack scope" do
      user.update!(slack_id: "U0MEMBER", slack_membership: "member")

      expect(userinfo(scope: "openid slack")).to include("slack_member" => true, "slack_id" => "U0MEMBER")
    end

    it "gives the identity verification status through the verification scope" do
      create(:verification, :verified, user:)

      expect(userinfo(scope: "openid verification")).to include("verification_status" => "verified")
      expect(userinfo(scope: "openid profile")).not_to include("verification_status")
    end

    it "gives the US residency result through the residency scope, never the state" do
      ResidencyCheck.create!(user:, source: "identity_call", evidence_type: "id_document", status: "decided",
                             us_resident: true, us_state: "WA", decided_at: Time.current)

      claims = userinfo(scope: "openid residency")
      expect(claims).to include("us_resident" => true, "us_residency_checked_on" => Date.current.iso8601)
      expect(claims.to_json).not_to include("WA")
      expect(userinfo(scope: "openid profile")).not_to include("us_resident")
    end

    describe "the age_band claim" do
      # A minor signs in only with guardian consent (see GuardianConsent), and
      # a user under 13 can't sign in at all. User#age_band covers under_13.
      before { create(:guardian_consent, :granted, user:) }

      it "gives the age group through the age scope" do
        { 13 => "13_17", 17 => "13_17", 18 => "18_plus" }.each do |age, band|
          user.update!(birthday: age.years.ago.to_date)

          expect(userinfo(scope: "openid age")).to include("age_band" => band)
        end
      end

      it "changes on the day the user turns 18" do
        user.update!(birthday: 18.years.ago.to_date + 1.day)
        expect(userinfo(scope: "openid age")).to include("age_band" => "13_17")

        travel 1.day
        expect(userinfo(scope: "openid age")).to include("age_band" => "18_plus")
      end

      it "is omitted when Weave has no birthday" do
        user.update!(birthday: nil)

        expect(userinfo(scope: "openid age")).not_to have_key("age_band")
      end

      it "is not sent without the age scope, and the birthday is never sent" do
        body = userinfo(scope: "openid profile")

        expect(body).not_to include("age_band", "birthday", "slack_birthday", "acknowledged_over_13_at")
      end
    end

    it "gives the linked social profiles through the social scope" do
      user.social_profiles.create!(provider: "github", uid: "583231", username: "octocat")

      expect(userinfo(scope: "openid social"))
        .to include("social_profiles" => [{ "provider" => "github", "id" => "583231", "username" => "octocat" }])
      expect(userinfo(scope: "openid profile")).not_to include("social_profiles")
    end

    describe "the patches claim" do
      let(:ganymede) { create(:patch, slug: "ganymede", name: "Project Ganymede") }
      let(:europa) { create(:patch, slug: "europa", name: "Europa") }

      def give(patch, key, to: user) = PatchRoleAssignment.create!(role: patch.roles.find_or_create_by!(key:) { |role| role.name = key.titleize }, assignee: to)

      it "maps each patch slug to the lead key and the patch's own role keys, sorted" do
        RoleGrants.grant!(user, "patch_lead", scope: ganymede.slug, reason: "spec")
        give(ganymede, "viewer")
        give(europa, "viewer")

        expect(userinfo(scope: "openid patches")).to include("patches" => { "europa" => ["viewer"], "ganymede" => %w[lead viewer] })
      end

      it "is an empty object when the user has no patch role" do
        expect(userinfo(scope: "openid patches")).to include("patches" => {})
      end

      it "leaves out a removed role" do
        give(europa, "viewer").destroy!

        expect(userinfo(scope: "openid patches")).to include("patches" => {})
      end

      it "is an empty object for an app whose scopes field does not list patches" do
        application.update!(scopes: "")
        give(europa, "viewer")

        expect(userinfo(scope: "openid patches")).to include("patches" => {})
      end

      it "is not sent without the patches scope" do
        give(europa, "viewer")

        expect(userinfo(scope: "openid profile")).not_to have_key("patches")
      end
    end

    describe "the groups claim" do
      before do
        %w[engineering design payroll].each do |slug|
          group = create(:group, name: slug.titleize, slug: slug)
          create(:group_membership, group: group, user: user)
          ApplicationAccessGrant.create!(application: application, grantee: group) unless slug == "payroll"
        end
      end

      it "lists only the user's groups that are linked to this app" do
        expect(userinfo(scope: "openid groups")).to include("groups" => %w[design engineering])
      end

      it "is in the id_token too" do
        groups_claims = verify_id_token(obtain_tokens(scope: "openid groups")["id_token"]).first

        expect(groups_claims["groups"]).to eq(%w[design engineering])
      end

      it "leaves out a linked group whose membership has expired" do
        Group::Membership.find_by!(group: Group.find_by!(slug: "design"), user: user).update!(expires_at: 30.minutes.from_now)
        token = obtain_tokens(scope: "openid groups").fetch("access_token")

        # Within the access token's 2-hour lifetime.
        travel 1.hour do
          get oauth_userinfo_path, headers: { "Authorization" => "Bearer #{token}" }
        end

        expect(response.parsed_body["groups"]).to eq(%w[engineering])
      end

      it "is an empty list when no linked group matches" do
        Group::Membership.where(user: user).destroy_all

        expect(userinfo(scope: "openid groups")).to include("groups" => [])
      end

      it "is not sent without the groups scope" do
        expect(userinfo(scope: "openid profile")).not_to have_key("groups")
      end
    end

    describe "the roles claim" do
      let(:other_application) { Doorkeeper::Application.create!(name: "Other", redirect_uri: "https://other.example.com/cb") }
      let(:reviewers) { create(:group, name: "Reviewers") }

      before do
        create(:group_membership, group: reviewers, user: user)
        %w[admin member reviewer].each { |key| ApplicationRole.create!(application: application, key: key, name: key.titleize) }
        role = ->(key) { ApplicationRole.find_by!(application: application, key: key) }
        ApplicationRoleAssignment.create!(role: role.call("member"), assignee: user)
        ApplicationRoleAssignment.create!(role: role.call("reviewer"), assignee: reviewers)
        other_role = ApplicationRole.create!(application: other_application, key: "owner", name: "Owner")
        ApplicationRoleAssignment.create!(role: other_role, assignee: user)
      end

      it "lists this app's roles that the user holds, directly or through a group" do
        expect(userinfo(scope: "openid roles")).to include("roles" => %w[member reviewer])
      end

      it "is in the id_token too" do
        claims = verify_id_token(obtain_tokens(scope: "openid roles")["id_token"]).first

        expect(claims["roles"]).to eq(%w[member reviewer])
      end

      it "drops a role held through a membership that has expired" do
        Group::Membership.find_by!(group: reviewers, user: user).update!(expires_at: 30.minutes.from_now)
        token = obtain_tokens(scope: "openid roles").fetch("access_token")

        travel 1.hour do
          get oauth_userinfo_path, headers: { "Authorization" => "Bearer #{token}" }
        end

        expect(response.parsed_body["roles"]).to eq(%w[member])
      end

      it "is an empty list when the user holds no role" do
        ApplicationRoleAssignment.delete_all

        expect(userinfo(scope: "openid roles")).to include("roles" => [])
      end

      it "is not sent without the roles scope" do
        expect(userinfo(scope: "openid profile")).not_to have_key("roles")
      end

      it "puts a group linked only by a role assignment in the groups claim" do
        expect(userinfo(scope: "openid groups")).to include("groups" => [reviewers.slug])
      end
    end

    it "omits slack_id for a user who is not in Slack yet" do
      body = userinfo(scope: "openid slack")

      expect(body).to include("slack_member" => false)
      expect(body).not_to have_key("slack_id")
    end

    it "does not leak claims from scopes that were not granted" do
      body = userinfo(scope: "openid profile")

      expect(body.keys).to match_array(
        %w[sub name given_name family_name preferred_username updated_at]
      )
    end

    it "does not leak email or phone into a profile-only response" do
      body = userinfo(scope: "openid profile")

      expect(body).not_to include("email", "email_verified", "phone_number", "admin", "slack_member", "slack_id")
    end

    # Weave served userinfo to any valid access token long before OIDC existed
    # here. The gem's own controller would 403 these; ours must not.
    it "still serves tokens that never asked for the openid scope" do
      body = userinfo(scope: "profile email")

      expect(response).to have_http_status(:ok)
      expect(body).to include("sub" => user.p_id, "email" => user.email)
    end

    it "rejects an unauthenticated request" do
      get oauth_userinfo_path

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
