# frozen_string_literal: true

# Didit (didit.me) as the digital ID provider. The member opens Didit's hosted
# page, shows an ID and takes a selfie. Didit checks the document and sends a
# webhook (Webhooks::DiditController). Weave then reads the decision here.
#
# API (docs.didit.me, read 2026-12-03):
#
#   POST   /v3/session/                  start, gives session_id and url
#   GET    /v3/session/{id}/decision/    the status and the values from the ID
#   DELETE /v3/session/{id}/delete/      permanent delete, with or without the face template
#   GET    /v3/biometric-templates/      the face templates that Didit kept
#   POST   /v3/biometric-templates/delete/   deletes face templates
#   GET    /v3/billing/balance/          the credit that is left, in USD
#
# Keys, from the environment or the credentials (didit.api_key and so on):
# DIDIT_API_KEY, DIDIT_WORKFLOW_ID (the workflow made in the Didit console)
# and DIDIT_WEBHOOK_SECRET.
#
# What Weave sends to Didit: the member's Weave ID (vendor_data), the public
# id of the attempt (metadata) and the return URL. No name and no email.
# Didit shows vendor_data and metadata in its console, and treats sessions
# with one vendor_data as one person. A guardian's ID check (GuardianIdCheck)
# uses the same calls with a GuardianConsent in place of the attempt, and
# sends the public id of the consent as vendor_data.
class DigitalIdProvider::Didit < DigitalIdProvider::Base
  BASE_URL = "https://verification.didit.me"
  WEBHOOK_TOLERANCE = 300 # seconds
  STATES = {
    "Approved" => :approved, "Declined" => :declined, "In Review" => :review,
    "Expired" => :expired, "Abandoned" => :expired, "Kyc Expired" => :expired
  }.freeze
  # Didit names the document in words: "Passport", "Identity Card",
  # "Driver's License", "Residence Permit" (docs.didit.me/reference/data-models,
  # checked 2026-12-03). Its other types ("Health Insurance Card", "Visa",
  # "Birth Certificate" and so on) are no ID for Weave and give nil.
  DOCUMENT_TYPES = {
    /passport/i => "passport", /driv/i => "driving_licence", /residen/i => "residence_permit", /identity|id card/i => "national_id_card"
  }.freeze

  class << self
    def setting(name)
      ENV["DIDIT_#{name.to_s.upcase}"].presence || Rails.application.credentials.dig(:didit, name).presence
    end

    def configured? = setting(:api_key).present? && setting(:workflow_id).present?

    # True when the webhook is from Didit: a fresh X-Timestamp and an
    # HMAC-SHA256 of the body with the webhook secret. X-Signature signs the
    # raw body. X-Signature-V2 signs the body as sorted, compact JSON. During
    # a secret rotation Didit also sends the -Previous headers, which fail
    # here: set the new secret in Weave at the time you rotate.
    def valid_webhook?(raw_body, signature:, signature_v2:, timestamp:, secret: setting(:webhook_secret))
      return false if secret.blank? || raw_body.blank?
      return false unless timestamp.to_s.match?(/\A\d+\z/) && (Time.current.to_i - timestamp.to_i).abs <= WEBHOOK_TOLERANCE

      matches?(signature, raw_body, secret) || matches?(signature_v2, canonical_json(raw_body), secret)
    end

    private

    def matches?(given, message, secret)
      return false if given.blank? || message.nil?

      ActiveSupport::SecurityUtils.secure_compare(OpenSSL::HMAC.hexdigest("SHA256", secret, message), given.to_s)
    end

    def canonical_json(raw_body)
      JSON.generate(normalise(JSON.parse(raw_body)))
    rescue JSON::ParserError
      nil
    end

    def normalise(value)
      case value
      when Hash then value.sort.to_h { |key, item| [key, normalise(item)] }
      when Array then value.map { |item| normalise(item) }
      when Float then value.finite? && value == value.to_i ? value.to_i : value
      else value
      end
    end

  end

  def initialize(connection: nil)
    super()
    @connection = connection
  end

  def key = "didit"

  def name = "Didit"

  # Without the webhook secret every webhook gets 401, and a member who
  # closes the tab before the return never gets a result. The path stays
  # closed, but deletes still run.
  def ready? = self.class.setting(:webhook_secret).present?

  def form_action_origins = ["https://verify.didit.me"]

  def start(verification, return_url:)
    data = request(:post, "/v3/session/", { workflow_id: self.class.setting(:workflow_id),
                                            vendor_data: DigitalIdProvider.reference_for(verification),
                                            metadata: DigitalIdProvider.metadata_for(verification), callback: return_url
})
    DigitalIdProvider::Session.new(id: data.fetch("session_id"), url: data.fetch("url"))
  rescue KeyError
    raise DigitalIdProvider::Error, "Didit gave no session"
  end

  def check(verification)
    data = request(:get, "/v3/session/#{session_id(verification)}/decision/")
    state = STATES.fetch(data["status"].to_s, :pending)
    state = :review if state == :approved && !full_check?(data)
    DigitalIdProvider::Check.new(state:, reading: (reading(data) if state == :approved))
  end

  # An approval counts only when it holds an approved liveness check and an
  # approved face match (docs.didit.me, the decision's liveness_checks and
  # face_matches). A workflow edited in the console without them would
  # otherwise verify members on a document photo alone. Anything else waits
  # for a person (:review), and the log says which part was missing.
  def full_check?(data)
    missing = %w[liveness_checks face_matches].reject do |part|
      Array(data[part]).any? { |item| item.is_a?(Hash) && item["status"] == "Approved" }
    end
    Rails.logger.error("Didit approval without an approved #{missing.join(' and ')}: held for review") if missing.any?
    missing.empty?
  end

  # With keep_face_days, Didit deletes the session and keeps a template of
  # the face (numbers, no image) for the duplicate face check. Without it,
  # privacy_erasure deletes the session and each template of the person. A
  # session that is gone already (404) counts as deleted.
  def delete(verification, keep_face_days: nil)
    days = keep_face_days.to_i
    body = days.positive? ? { retain_face_embeddings: true, face_retention_days: days } : { deletion_instruction: "privacy_erasure" }
    request(:delete, "/v3/session/#{session_id(verification)}/delete/", body, missing_ok: true)
    true
  end

  # Deletes the face templates of one person. Didit's vendor_data filter
  # matches a part of the text, so Weave deletes by template id, and only
  # the templates whose vendor_data is the reference.
  def erase_faces(reference)
    reference = reference.to_s
    raise DigitalIdProvider::Error, "The reference is not safe in a URL" unless reference.match?(/\A[\w-]{8,}\z/)

    loop do
      data = request(:get, "/v3/biometric-templates/?vendor_data=#{reference}&limit=100")
      found = data.is_a?(Hash) ? Array(data["results"]) : Array(data)
      ids = found.select { |item| item.is_a?(Hash) && item["vendor_data"].to_s == reference }.filter_map { |item| item["uuid"] }
      return true if ids.empty?

      request(:post, "/v3/biometric-templates/delete/", { template_uuids: ids })
      return true if found.size < 100
    end
  end

  # The credit of the organization: the free credit of the month and any
  # top-up. Didit takes from it when a part of a check finishes. The API key
  # must be able to read billing data (the primary key can).
  def balance
    data = request(:get, "/v3/billing/balance/")
    cents = (BigDecimal(data.fetch("balance").to_s) * 100).floor
    DigitalIdProvider::Balance.new(cents:, auto_refill: data["auto_refill_enabled"] == true)
  rescue KeyError, ArgumentError
    raise DigitalIdProvider::Error, "Didit gave no balance"
  end

  private

  def session_id(verification)
    id = verification.digital_id_session_id
    # The id goes into the URL path.
    raise DigitalIdProvider::Error, "The attempt has no Didit session" unless id.to_s.match?(/\A[\w-]+\z/)

    id
  end

  def connection
    @connection ||= Faraday.new(url: BASE_URL, request: { timeout: 10, open_timeout: 5 })
  end

  def request(method, path, body = nil, missing_ok: false)
    headers = { "x-api-key" => self.class.setting(:api_key).to_s, "Content-Type" => "application/json", "Accept" => "application/json" }
    response = connection.run_request(method, path, body&.to_json, headers)
    return {} if missing_ok && response.status == 404
    # The body can hold values from the ID, so the error has the status only.
    unless response.success?
      raise DigitalIdProvider::Error, "Didit answered #{response.status} for #{method.to_s.upcase} #{path.sub(/\/session\/[^\/]+/, '/session/:id')}"
    end

    response.body.present? ? JSON.parse(response.body) : {}
  rescue Faraday::Error, JSON::ParserError => e
    raise DigitalIdProvider::Error, "Didit request failed: #{e.class}"
  end

  # The approved document check of the session. Other checks in the list (a
  # database lookup, a wallet) have other fields.
  def reading(data)
    checks = Array(data["id_verifications"]).select { |item| item.is_a?(Hash) && (item["verification_method"] || "document") == "document" }
    item = checks.find { |check| check["status"] == "Approved" } || checks.first
    return nil if item.nil?

    country = alpha2(item["issuing_state"])
    DigitalIdProvider::Reading.new(
      document_type: document_type(item["document_type"], country),
      issuing_country: country,
      document_number: item["document_number"].presence,
      national_id: item["personal_number"].presence,
      legal_name: item["full_name"].presence || [item["first_name"], item["last_name"]].compact_blank.join(" ").presence,
      date_of_birth: date(item["date_of_birth"]),
      issuing_region: (us_state(item.dig("parsed_address", "region")) if country == "US"),
      place_of_birth: item["place_of_birth"].presence
    )
  end

  # The US issues no national ID card: a US "Identity Card" is a state ID
  # card, numbered by its state (VerificationIdentifiers).
  def document_type(text, country = nil)
    type = DOCUMENT_TYPES.find { |pattern, _type| text.to_s.match?(pattern) }&.last
    type == "national_id_card" && country == "US" ? "state_id_card" : type
  end

  # Didit gives three-letter country codes.
  def alpha2(code)
    code = code.to_s.upcase
    return code if code.match?(/\A[A-Z]{2}\z/)

    ISO3166::Country.find_country_by_alpha3(code)&.alpha2
  end

  def date(text)
    Date.iso8601(text.to_s)
  rescue Date::Error
    nil
  end

  # The state of a US address, as a code ("VT") or a name ("Vermont").
  def us_state(region)
    region = region.to_s.strip
    return nil if region.empty?
    return region.upcase if ResidencyCheck::US_STATES.key?(region.upcase)

    ResidencyCheck::US_STATES.find { |_code, name| name.to_s.casecmp?(region) }&.first
  end

end
