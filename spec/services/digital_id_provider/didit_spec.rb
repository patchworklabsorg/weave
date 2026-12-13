# frozen_string_literal: true

require "rails_helper"

RSpec.describe DigitalIdProvider::Didit do
  let(:stubs) { Faraday::Adapter::Test::Stubs.new }
  let(:connection) { Faraday.new(url: described_class::BASE_URL) { |faraday| faraday.adapter :test, stubs } }
  let(:provider) { described_class.new(connection:) }
  let(:verification) { build_stubbed(:verification, user: member, verification_method: "digital_id_call", digital_id_session_id: "1111-aaaa") }
  let(:json) { { "Content-Type" => "application/json" } }

  before do
    allow(described_class).to receive(:setting) { |name| { api_key: "key-1", workflow_id: "wf-1", webhook_secret: "whsec" }[name] }
  end

  def member = @member ||= build_stubbed(:user, p_id: "PWL0123456789")

  def decision(status: "Approved", workflow_id: "wf-1", liveness: "Approved", face_match: "Approved", **item)
    {
      session_id: "1111-aaaa", status:, workflow_id:,
      liveness_checks: [{ node_id: "feature_liveness", status: liveness }],
      face_matches: [{ node_id: "feature_face_match", status: face_match }],
      id_verifications: [{
        node_id: "feature_ocr_1", status: "Approved", verification_method: "document", document_type: "Identity Card",
        document_number: "CAA000000", personal_number: "99999999R", date_of_birth: "1980-01-01", issuing_state: "ESP",
        first_name: "Carmen", last_name: "Española Española", full_name: "Carmen Española Española", place_of_birth: "Madrid",
        parsed_address: { region: "Madrid", country: "ES" }
      }.merge(item)]
    }.to_json
  end

  describe ".configured?" do
    it "needs the API key and the workflow, and the webhook secret to open the path" do
      expect(described_class).to be_configured
      expect(provider).to be_ready

      allow(described_class).to receive(:setting) { |name| { api_key: "key-1", workflow_id: "wf-1" }[name] }
      expect(described_class).to be_configured
      expect(provider).not_to be_ready

      allow(described_class).to receive(:setting).and_return(nil)
      expect(described_class).not_to be_configured
    end
  end

  describe "#start" do
    it "makes a session with the Weave ID and the attempt's public id, and returns its id and URL" do
      sent = nil
      stubs.post("/v3/session/") do |env|
        sent = { body: env.body, headers: env.request_headers.to_h }
        [201, json, { session_id: "1111-aaaa", url: "https://verify.didit.me/session/tok", status: "Not Started" }.to_json]
      end

      session = provider.start(verification, return_url: "https://weave.example/verification/digital_id/return")

      expect(session).to have_attributes(id: "1111-aaaa", url: "https://verify.didit.me/session/tok")
      expect(sent[:headers]["x-api-key"]).to eq("key-1")
      expect(JSON.parse(sent[:body])).to eq(
        "workflow_id" => "wf-1", "vendor_data" => "PWL0123456789",
        "metadata" => { "kind" => "member", "weave_id" => "PWL0123456789", "attempt" => verification.public_id },
        "callback" => "https://weave.example/verification/digital_id/return"
      )
      expect(sent[:body]).not_to include(member.email)
    end

    it "names a guardian by the consent, with the member's Weave ID next to it" do
      consent = build_stubbed(:guardian_consent, user: member)
      sent = nil
      stubs.post("/v3/session/") do |env|
        sent = JSON.parse(env.body)
        [201, json, { session_id: "2222-bbbb", url: "https://verify.didit.me/session/tok" }.to_json]
      end

      provider.start(consent, return_url: "https://weave.example/guardian-id-check/return")

      expect(sent).to include("vendor_data" => consent.public_id,
                              "metadata"    => { "kind" => "guardian", "member_weave_id" => "PWL0123456789", "consent" => consent.public_id })
    end

    it "raises an error without the response body when Didit refuses" do
      stubs.post("/v3/session/") { [403, json, { detail: "secret detail" }.to_json] }

      expect { provider.start(verification, return_url: "https://weave.example/back") }
        .to raise_error(DigitalIdProvider::Error, "Didit answered 403 for POST /v3/session/")
    end

    it "raises an error when Didit can't be reached" do
      stubs.post("/v3/session/") { raise Faraday::ConnectionFailed, "down" }

      expect { provider.start(verification, return_url: "https://weave.example/back") }.to raise_error(DigitalIdProvider::Error)
    end
  end

  describe "#check" do
    it "reads an approved document into two-letter countries and Weave's document types" do
      stubs.get("/v3/session/1111-aaaa/decision/") { [200, json, decision] }

      check = provider.check(verification)

      expect(check.state).to eq(:approved)
      expect(check.reading).to have_attributes(
        document_type: "national_id_card", issuing_country: "ES", document_number: "CAA000000", national_id: "99999999R",
        legal_name: "Carmen Española Española", date_of_birth: Date.new(1980, 1, 1), issuing_region: nil, place_of_birth: "Madrid"
      )
    end

    it "reads the state of a US driving licence from the address" do
      stubs.get("/v3/session/1111-aaaa/decision/") do
        [200, json, decision(document_type: "Driver's License", issuing_state: "USA", personal_number: nil, place_of_birth: nil,
                             parsed_address: { region: "Vermont", country: "US" })]
      end

      expect(provider.check(verification).reading).to have_attributes(document_type: "driving_licence", issuing_country: "US",
                                                                      issuing_region: "VT", national_id: nil, place_of_birth: nil)
    end

    it "puts an approval without a liveness pass or a face match pass in review" do
      [{ liveness: "Declined" }, { face_match: "In Review" }, { liveness: nil }].each do |change|
        stubs.get("/v3/session/1111-aaaa/decision/") { [200, json, decision(**change)] }
        check = described_class.new(connection: Faraday.new(url: described_class::BASE_URL) { |f| f.adapter :test, stubs }).check(verification)
        expect(check).to have_attributes(state: :review, reading: nil), change.inspect
      end
    end

    it "reads a US identity card as a state ID card, with its state" do
      stubs.get("/v3/session/1111-aaaa/decision/") do
        [200, json, decision(document_type: "Identity Card", issuing_state: "USA", personal_number: nil, place_of_birth: nil,
                             parsed_address: { region: "Vermont", country: "US" })]
      end

      reading = provider.check(verification).reading
      expect(reading).to have_attributes(document_type: "state_id_card", issuing_country: "US", issuing_region: "VT")
      expect(reading).to be_state_scoped
      expect(reading).to be_shows_us_residency
    end

    it "maps the statuses and gives no reading unless approved" do
      { "Not Started" => :pending, "In Progress" => :pending, "Declined" => :declined, "In Review" => :review,
        "Expired" => :expired, "Abandoned" => :expired, "Kyc Expired" => :expired, "Something New" => :pending
}.each do |status, state|
        stubs.get("/v3/session/1111-aaaa/decision/") { [200, json, decision(status:)] }

        expect(provider.check(verification)).to have_attributes(state:, reading: nil)
        stubs.instance_variable_get(:@stack).clear
      end
    end

    it "hides the values in inspect" do
      stubs.get("/v3/session/1111-aaaa/decision/") { [200, json, decision] }

      expect(provider.check(verification).reading.inspect).not_to include("CAA000000")
    end

    it "refuses a session id that is not safe in a URL" do
      verification.digital_id_session_id = "../../x"

      expect { provider.check(verification) }.to raise_error(DigitalIdProvider::Error)
    end
  end

  describe "#delete" do
    it "asks for a privacy erasure" do
      sent = nil
      stubs.delete("/v3/session/1111-aaaa/delete/") do |env|
        sent = env.body
        [200, json, { session_id: "1111-aaaa" }.to_json]
      end

      expect(provider.delete(verification)).to be(true)
      expect(JSON.parse(sent)).to eq("deletion_instruction" => "privacy_erasure")
    end

    it "keeps a face template for the days that Weave gives" do
      sent = nil
      stubs.delete("/v3/session/1111-aaaa/delete/") do |env|
        sent = env.body
        [200, json, { session_id: "1111-aaaa", face_retention_outcome: "retained_with_user" }.to_json]
      end

      expect(provider.delete(verification, keep_face_days: 365)).to be(true)
      expect(JSON.parse(sent)).to eq("retain_face_embeddings" => true, "face_retention_days" => 365)
    end

    it "counts a session that is gone as deleted" do
      stubs.delete("/v3/session/1111-aaaa/delete/") { [404, json, "{}"] }

      expect(provider.delete(verification)).to be(true)
    end

    it "raises for another error, so the job tries again" do
      stubs.delete("/v3/session/1111-aaaa/delete/") { [500, json, "{}"] }

      expect { provider.delete(verification) }.to raise_error(DigitalIdProvider::Error)
    end
  end

  describe "#erase_faces" do
    it "deletes only the templates whose vendor_data is the reference" do
      listed = { results: [{ uuid: "t-1", vendor_data: "PWL0123456789" }, { uuid: "t-2", vendor_data: "PWL01234567890" }] }
      sent = nil
      stubs.get("/v3/biometric-templates/?vendor_data=PWL0123456789&limit=100") { [200, json, listed.to_json] }
      stubs.post("/v3/biometric-templates/delete/") do |env|
        sent = JSON.parse(env.body)
        [200, json, { results: [{ uuid: "t-1", outcome: "purged" }] }.to_json]
      end

      expect(provider.erase_faces("PWL0123456789")).to be(true)
      expect(sent).to eq("template_uuids" => ["t-1"])
    end

    it "deletes nothing when Didit has no template" do
      stubs.get("/v3/biometric-templates/?vendor_data=PWL0123456789&limit=100") { [200, json, { results: [] }.to_json] }

      expect(provider.erase_faces("PWL0123456789")).to be(true)
      stubs.verify_stubbed_calls
    end

    it "refuses a reference that is not safe in a URL" do
      expect { provider.erase_faces("a&delete_all=true") }.to raise_error(DigitalIdProvider::Error)
    end
  end

  describe "#balance" do
    it "reads the credit in cents and the automatic top-up" do
      stubs.get("/v3/billing/balance/") { [200, json, { balance: "7.3450", auto_refill_enabled: false }.to_json] }

      expect(provider.balance).to eq(DigitalIdProvider::Balance.new(cents: 734, auto_refill: false))
    end

    it "raises when the key can't read billing data" do
      stubs.get("/v3/billing/balance/") { [403, json, "{}"] }

      expect { provider.balance }.to raise_error(DigitalIdProvider::Error)
    end

    it "raises for an answer with no number" do
      stubs.get("/v3/billing/balance/") { [200, json, { balance: "n/a" }.to_json] }

      expect { provider.balance }.to raise_error(DigitalIdProvider::Error, "Didit gave no balance")
    end
  end

  describe ".valid_webhook?" do
    def body = '{"webhook_type": "status.updated", "session_id": "1111-aaaa", "status": "Approved", "score": 100.0, "name": "Española"}'

    def now = Time.current.to_i.to_s

    def hmac(message) = OpenSSL::HMAC.hexdigest("SHA256", "whsec", message)

    it "accepts a signature of the raw body" do
      expect(described_class.valid_webhook?(body, signature: hmac(body), signature_v2: nil, timestamp: now)).to be(true)
    end

    it "accepts a signature of the sorted, compact JSON with whole floats as integers" do
      canonical = '{"name":"Española","score":100,"session_id":"1111-aaaa","status":"Approved","webhook_type":"status.updated"}'

      expect(described_class.valid_webhook?(body, signature: nil, signature_v2: hmac(canonical), timestamp: now)).to be(true)
    end

    it "refuses a wrong signature, an old timestamp and a missing secret" do
      expect(described_class.valid_webhook?(body, signature: hmac("#{body} "), signature_v2: "nope", timestamp: now)).to be(false)
      expect(described_class.valid_webhook?(body, signature: hmac(body), signature_v2: nil, timestamp: (Time.current.to_i - 600).to_s)).to be(false)
      expect(described_class.valid_webhook?(body, signature: hmac(body), signature_v2: nil, timestamp: "soon")).to be(false)
      expect(described_class.valid_webhook?(body, signature: hmac(body), signature_v2: nil, timestamp: now, secret: nil)).to be(false)
    end
  end
end
