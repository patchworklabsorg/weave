# frozen_string_literal: true

require "rails_helper"

# The app registry behind the shared command bar. It is vendored from
# patchworklabsorg/needle and is both the list of apps this bar may ask and
# the allowlist of origins that may read a person's search results here, so a
# mistake in it is a security mistake.
RSpec.describe CommandBar do
  describe ".allowed_origin?" do
    it "allows an app in the registry" do
      described_class.origins.each do |origin|
        expect(described_class.allowed_origin?(origin)).to be(true), origin
      end
    end

    it "refuses anything else" do
      [
        nil,
        "",
        "https://evil.example",
        # Ends with the right letters and is a different site. This is why the
        # check is an exact string and never a suffix.
        "https://weave.patchworklabs.org.evil.example",
        # Right host, wrong scheme and port: an origin is all three.
        described_class.own_origin.to_s.sub("http", "ftp"),
        "#{described_class.own_origin}:8443"
      ].each do |origin|
        expect(described_class.allowed_origin?(origin)).to be(false), origin.inspect
      end
    end
  end

  # Weave runs staging with RAILS_ENV=production. If the environment came from
  # Rails.env, staging would embed production's origins: its bar would ask the
  # production apps, and production origins would be in staging's CORS
  # allowlist. So this is a security check, not a tidiness one.
  describe ".environment" do
    it "is staging when Weave says it is staging, whatever Rails.env says" do
      allow(Weave).to receive(:staging?).and_return(true)
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("production"))

      expect(described_class.environment).to eq("staging")
    end

    it "is production only when Rails.env is production and it is not staging" do
      allow(Weave).to receive(:staging?).and_return(false)
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("production"))

      expect(described_class.environment).to eq("production")
    end

    it "is development otherwise" do
      allow(Weave).to receive(:staging?).and_return(false)

      expect(described_class.environment).to eq("development")
    end
  end

  # One environment's apps must never appear in another's list. A single shared
  # origin would let a staging bar read production results, or the other way
  # round.
  describe "the environments" do
    it "share no origin" do
      lists = %w[production staging development].index_with { |environment| described_class.origins(environment) }

      lists.each_key do |environment|
        others = lists.except(environment).values.flatten
        expect(lists[environment] & others).to be_empty, environment
      end
    end
  end

  describe ".peer_origins" do
    it "does not include this app" do
      expect(described_class.peer_origins).not_to include(described_class.own_origin)
    end

    it "is what the content security policy allows the bar to reach" do
      policy = Rails.application.config.content_security_policy
      expect(policy.connect_src).to include(*described_class.peer_origins)
    end
  end

  describe "the file it reads" do
    # Not a second copy in config. The vendored one is under the hash check
    # bin/check-vendored-needle runs, so an edit to it fails the build; a copy
    # anywhere else could widen the CORS allowlist quietly.
    it "is the vendored copy, beside the code it ships with" do
      path = Pathname.new(described_class::PATH)

      expect(path.to_s).to end_with("vendor/needle/apps.json")
      expect(path).to exist
      expect(path.dirname.join("NEEDLE-VERSION")).to exist
    end

    it "is the only copy of the registry in the repo" do
      copies = Dir.glob(Rails.root.join("{app,config,lib,vendor}/**/apps.json"))

      expect(copies).to eq([described_class::PATH])
    end
  end

  describe "the vendored file" do
    %w[production staging development].each do |environment|
      it "names an origin and a key for every app in #{environment}" do
        apps = described_class.apps(environment)
        expect(apps).not_to be_empty
        apps.each do |app|
          expect(app["key"]).to be_present
          expect(app["origin"]).to match(/\Ahttps?:\/\//)
        end
      end
    end

    it "knows which entry is Weave in every environment" do
      %w[production staging development].each do |environment|
        expect(described_class.own_origin(environment)).to be_present, environment
      end
    end

    # A pasted id is routed by its prefix, so Weave's entry must own every
    # prefix Weave can actually resolve, or the bar sends people nowhere.
    it "claims every prefix AdminPublicIdLookup can resolve" do
      weave = described_class.apps.find { |app| app["key"] == described_class::KEY }
      known = AdminPublicIdLookup::RECORDS.keys

      expect(weave["prefixes"]).to include(*known)
    end

    # Staging mints SPWL ids and production PWL ones (Weave.p_id_prefix). The
    # bar routes a pasted id by this pattern, so a stale prefix here sends
    # people to the wrong environment or nowhere at all.
    { "production" => "PWL", "staging" => "SPWL", "development" => "PWL" }.each do |environment, prefix|
      it "matches the p_id prefix Weave mints in #{environment}" do
        weave = described_class.apps(environment).find { |app| app["key"] == described_class::KEY }
        patterns = weave["idPatterns"].map { |source| Regexp.new("\\A(?:#{source})\\z", Regexp::IGNORECASE) }
        sample = "#{prefix}8724F96B89"

        expect(prefix).to eq(Weave.p_id_prefix("WEAVE_ENV" => environment == "staging" ? "staging" : nil))
        expect(patterns).to include(satisfy { |pattern| pattern.match?(sample) }), environment
        # The other environment's id must not match, or staging would claim a
        # production id as its own and open a record that is not there.
        other = environment == "staging" ? "PWL8724F96B89" : "SPWL8724F96B89"
        expect(patterns).to all(satisfy { |pattern| !pattern.match?(other) }), environment
      end
    end

    it "serves the page a list of apps and nothing else" do
      page = JSON.parse(described_class.to_json_for_page)

      expect(page.keys).to eq(["apps"])
      expect(page["apps"].map { |app| app["origin"] }).to eq(described_class.origins)
    end

    # A key starting with "$" is a note to whoever reads the registry, in prose.
    # The browser has no use for it, and one of them names a Krater site code,
    # which no page may carry.
    it "leaves the registry's own notes out of the page" do
      page = JSON.parse(described_class.to_json_for_page)

      expect(page["apps"].flat_map(&:keys)).to all(satisfy { |key| !key.start_with?("$") })
      expect(described_class.apps.flat_map(&:keys)).to include(a_string_starting_with("$"))
    end

    # The bar asks this app through local-search and calls an entry a peer when
    # its origin is not window.location.origin. With a "search" in its own
    # entry, Weave becomes a peer of Weave at any origin that is not the
    # registry's (127.0.0.1 for localhost, a tunnel, a preview host): the fetch
    # goes to an origin connect-src does not hold, and the bar lists Weave twice
    # with one line saying it did not answer. The strip is here, never in
    # apps.json, where that key is how every other app's bar reaches this one.
    it "does not let Weave be its own peer" do
      %w[production staging development].each do |environment|
        own = JSON.parse(described_class.to_json_for_page(environment))["apps"]
                  .find { |app| app["key"] == described_class::KEY }

        expect(own).not_to have_key("search"), environment
        expect(own["prefixes"]).to be_present, environment
        expect(described_class.apps(environment).find { |app| app["key"] == described_class::KEY })
          .to have_key("search"), environment
      end
    end

    it "keeps the search of every app that is a peer" do
      peers = JSON.parse(described_class.to_json_for_page)["apps"]
                  .reject { |app| app["key"] == described_class::KEY }

      expect(peers).to all(have_key("search"))
    end
  end

  describe ".person_key" do
    # The bar keeps the recent picks of one person, and the picks carry each
    # row's label and hint (a member's email and public id). The value is the
    # only thing it compares, so it says nothing about the person.
    it "is stable for a p_id and is not the p_id" do
      p_id = "PWL5A1B2C3D4"
      again = +"PWL5A1B2C3D" << "4"

      expect(described_class.person_key(p_id)).to eq(described_class.person_key(again))
      expect(described_class.person_key(p_id)).not_to eq(described_class.person_key("PWL5A1B2C3D5"))
      expect(described_class.person_key(p_id)).not_to include(p_id)
    end

    it "is empty for nobody, which keeps no picks at all" do
      expect(described_class.person_key(nil)).to eq("")
      expect(described_class.person_key("")).to eq("")
    end

    # The page sets `person`, and only a copy of needle from v0.1.3 or later
    # reads it. On an older copy the attribute is ignored, one list of recent
    # picks is kept for the whole browser, every hash check still passes and
    # nothing warns. This is the one check that catches a copy vendored out of
    # order.
    it "is read by the vendored copy of needle" do
      needle = Rails.root.join("vendor/needle/needle.js").read

      expect(needle).to include('getAttribute("person")')
      expect(needle).to include("forgetRecent")
    end
  end
end
