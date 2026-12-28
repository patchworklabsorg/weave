# frozen_string_literal: true

require "rails_helper"

# Every helper takes the environment as an argument, so these pass plain hashes
# instead of mutating ENV.
RSpec.describe Weave do
  describe ".blazer_database_url" do
    let(:env) { { "DB_HOST" => "weave-db", "DB_PORT" => "5432", "POSTGRES_DB" => "weave_production" } }

    it "signs in as the read-only role when its password is set" do
      url = described_class.blazer_database_url(env.merge("BLAZER_DB_PASSWORD" => "a/b+c @d"))

      config = ActiveRecord::DatabaseConfigurations::ConnectionUrlResolver.new(url).to_hash
      expect(config).to include(
        adapter: "postgresql", username: "weave_read", password: "a/b+c @d",
        host: "weave-db", port: 5432, database: "weave_production"
      )
    end

    it "uses the app's own connection without it" do
      expect(described_class.blazer_database_url(env)).to be_nil
      expect(described_class.blazer_database_url(env.merge("BLAZER_DB_PASSWORD" => "", "DATABASE_URL" => "postgresql://x/y")))
        .to eq("postgresql://x/y")
    end
  end

  describe ".staging?" do
    it "is true only for WEAVE_ENV=staging" do
      expect(described_class.staging?("WEAVE_ENV" => "staging")).to be(true)
      expect(described_class.staging?("WEAVE_ENV" => "production")).to be(false)
      expect(described_class.staging?({})).to be(false)
    end
  end

  describe ".credentials_deployment" do
    it "names staging's credentials on staging" do
      expect(described_class.credentials_deployment("WEAVE_ENV" => "staging")).to eq("staging")
    end

    it "is nil when WEAVE_ENV is unset, keeping Rails' own resolution" do
      expect(described_class.credentials_deployment({})).to be_nil
    end
  end

  describe ".host and .url" do
    it "default to the production host" do
      expect(described_class.host({})).to eq("weave.patchworklabs.org")
      expect(described_class.url({})).to eq("https://weave.patchworklabs.org")
    end

    it "follow APP_HOST" do
      env = { "APP_HOST" => "weave-staging.patchworklabs.org" }

      expect(described_class.host(env)).to eq("weave-staging.patchworklabs.org")
      expect(described_class.url(env)).to eq("https://weave-staging.patchworklabs.org")
    end

    it "ignore a blank APP_HOST" do
      expect(described_class.host("APP_HOST" => " ")).to eq("weave.patchworklabs.org")
    end
  end

  describe ".data_page_url" do
    it "is the public page about what Patchwork Labs does with member data" do
      expect(described_class.data_page_url).to eq("https://patchworklabs.org/your-data")
    end
  end

  describe ".p_id_prefix" do
    it "is SPWL on staging, so sandbox IDs can't pass for real ones" do
      expect(described_class.p_id_prefix("WEAVE_ENV" => "staging")).to eq("SPWL")
    end

    it "is PWL everywhere else" do
      expect(described_class.p_id_prefix({})).to eq("PWL")
    end
  end

  describe ".mail_allowlist" do
    let(:staging) { { "WEAVE_ENV" => "staging" } }

    it "is nil without the credential outside staging" do
      expect(described_class.mail_allowlist(credentials: {}, env: {})).to be_nil
    end

    # A missing credential must not silently turn staging into "mail everyone".
    it "is an empty list, allowing nobody, without the credential on staging" do
      expect(described_class.mail_allowlist(credentials: {}, env: staging)).to eq([])
    end

    it "trims and downcases a list" do
      credentials = { mail_allowlist: [" @PatchworkLabs.org", "Ops@Example.com ", ""] }

      expect(described_class.mail_allowlist(credentials: credentials, env: staging))
        .to eq(["@patchworklabs.org", "ops@example.com"])
    end

    it "accepts a comma-separated string" do
      credentials = { mail_allowlist: "@patchworklabs.org, ops@example.com,," }

      expect(described_class.mail_allowlist(credentials: credentials, env: {}))
        .to eq(["@patchworklabs.org", "ops@example.com"])
    end

    it "is an empty list, allowing nobody, when the credential is empty" do
      expect(described_class.mail_allowlist(credentials: { mail_allowlist: [] }, env: {})).to eq([])
    end
  end

  describe ".signup_blocked_domains" do
    it "is empty without the credential" do
      expect(described_class.signup_blocked_domains(credentials: {})).to eq([])
    end

    it "trims, downcases and drops a leading @ from a list or a comma-separated string" do
      expect(described_class.signup_blocked_domains(credentials: { signup_blocked_domains: [" @Blocked.Example", ""] }))
        .to eq(["blocked.example"])
      expect(described_class.signup_blocked_domains(credentials: { signup_blocked_domains: "a.example, @b.example,," }))
        .to eq(["a.example", "b.example"])
    end
  end

  describe ".signup_blocked?" do
    let(:credentials) { { signup_blocked_domains: ["blocked.example"] } }

    it "matches the domain and its subdomains, ignoring case" do
      expect(described_class.signup_blocked?("ada@blocked.example", credentials: credentials)).to be(true)
      expect(described_class.signup_blocked?(" Ada@Mail.Blocked.Example ", credentials: credentials)).to be(true)
    end

    # Reserved names (RFC 2606) are entered as bare labels: "test" blocks *.test.
    it "lets an entry without a dot block a whole top-level domain" do
      credentials = { signup_blocked_domains: ["test"] }

      expect(described_class.signup_blocked?("ada@foo.test", credentials: credentials)).to be(true)
      expect(described_class.signup_blocked?("ada@test.com", credentials: credentials)).to be(false)
    end

    it "does not match a different domain with the same ending" do
      expect(described_class.signup_blocked?("ada@notblocked.example", credentials: credentials)).to be(false)
      expect(described_class.signup_blocked?("blocked.example@other.example", credentials: credentials)).to be(false)
    end

    it "is false without an @ or without the credential" do
      expect(described_class.signup_blocked?("blocked.example", credentials: credentials)).to be(false)
      expect(described_class.signup_blocked?("ada@blocked.example", credentials: {})).to be(false)
    end
  end

  describe ".oauth_base_url" do
    it "follows APP_HOST in production, so staging names itself" do
      expect(described_class.oauth_base_url(rails_env: "production", env: {})).to eq("https://weave.patchworklabs.org")
      expect(described_class.oauth_base_url(rails_env: "production", env: { "APP_HOST" => "staging.example.org" })).to eq("https://staging.example.org")
    end

    it "is a fixed local URL elsewhere" do
      expect(described_class.oauth_base_url(rails_env: "test", env: {})).to eq("http://www.example.com")
      expect(described_class.oauth_base_url(rails_env: "development", env: {})).to eq("http://localhost:3000")
    end

    it "lets OIDC_ISSUER win, but not a blank one" do
      expect(described_class.oauth_base_url(rails_env: "production", env: { "OIDC_ISSUER" => "https://id.example.org" })).to eq("https://id.example.org")
      expect(described_class.oauth_base_url(rails_env: "production", env: { "OIDC_ISSUER" => " " })).to eq("https://weave.patchworklabs.org")
    end
  end

  describe ".mail_domain, .mail_address, .mail_from and .contact_address" do
    it "default to the production host" do
      expect(described_class.mail_domain({})).to eq("weave.patchworklabs.org")
      expect(described_class.mail_address({})).to eq("hi@weave.patchworklabs.org")
      expect(described_class.mail_from({})).to eq("Weave <hi@weave.patchworklabs.org>")
      expect(described_class.contact_address).to eq("team@patchworklabs.org")
    end

    it "follow MAIL_DOMAIN" do
      env = { "MAIL_DOMAIN" => "staging.example.org" }

      expect(described_class.mail_address(env)).to eq("hi@staging.example.org")
      expect(described_class.mail_from(env)).to eq("Weave <hi@staging.example.org>")
    end

    it "ignore a blank MAIL_DOMAIN" do
      expect(described_class.mail_domain("MAIL_DOMAIN" => " ")).to eq("weave.patchworklabs.org")
    end
  end
end
