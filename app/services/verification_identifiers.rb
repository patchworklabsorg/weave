# frozen_string_literal: true

# The identifiers on an ID that the Knot will need (see docs/KYC.md): document
# type, issuing country, document number, national identity number (where the
# country issues one), legal name and date of birth.
#
# Weave NEVER stores these values. The verifier types them at the decision.
# VerificationFlow.decide gives them to the subscribers of EVENT, inside the
# transaction of the decision, and then drops them. A subscriber that keeps
# anything must keep only a one-way hash. A subscriber that raises rolls back
# the decision.
#
#   ActiveSupport::Notifications.subscribe(VerificationIdentifiers::EVENT) do |event|
#     event.payload => { verification:, outcome:, identifiers: }
#   end
#
# #inspect and #to_s hide the values, so a log line or an error report can't
# show them.
#
# Answers and extra fields, all optional in the constructor:
# - national_id_absent: the verifier's answer "this document does not show a
#   national identity number". It is needed only when the issuing country has
#   a lifetime number (KnotSettings.lifetime_national_id_countries) and the
#   national_id field is empty.
# - issuing_region: the US state of a US driving licence or a US state ID
#   card (two letters). Each state numbers its own licences and ID cards, so
#   the number alone is not unique. A state ID card is US only.
# - country_of_birth: two letters, from the place of birth on the ID. A pass
#   needs it, or country_of_birth_absent ("this document does not show a
#   place of birth").
# Weave stores none of them, only the hashes (see KnotHasher).
VerificationIdentifiers = Data.define(:document_type, :issuing_country, :document_number, :national_id,
                                      :legal_name, :date_of_birth, :national_id_absent, :issuing_region,
                                      :country_of_birth, :country_of_birth_absent) do
  self::EVENT = "identifiers.verification"
  self::REQUIRED = %i[document_type issuing_country document_number legal_name date_of_birth].freeze
  self::TWO_LETTERS = /\A[A-Z]{2}\z/
  # US documents that each state numbers itself: the digest includes the state.
  self::STATE_SCOPED_DOCUMENT_TYPES = %w[driving_licence state_id_card].freeze
  # Document types that only the US issues.
  self::US_ONLY_DOCUMENT_TYPES = %w[state_id_card].freeze

  def initialize(national_id_absent: false, issuing_region: nil, country_of_birth: nil, country_of_birth_absent: false, **values)
    super(national_id_absent: national_id_absent == true, issuing_region:, country_of_birth:,
          country_of_birth_absent: country_of_birth_absent == true, **values)
  end

  # From the decision form. Blank values become nil, and the date is parsed.
  def self.from_params(params)
    values = members.index_with { |key| params[key].to_s.strip.presence }
    values[:national_id_absent] = values[:national_id_absent] == "1"
    values[:country_of_birth_absent] = values[:country_of_birth_absent] == "1"
    %i[issuing_country issuing_region country_of_birth].each { |key| values[key] = values[key]&.upcase }
    values[:date_of_birth] = Date.iso8601(values[:date_of_birth]) if values[:date_of_birth]
    new(**values)
  rescue Date::Error
    new(**values, date_of_birth: :invalid)
  end

  # Error messages by field. Empty when the identifiers can be used.
  def errors = basic_errors.merge(document_scope_errors) { |_key, basic, _scope| basic }

  # A document type that the issuing country does not issue. A pass or a
  # name change refuses it. A fail stores no hashes, so it does not check it
  # (VerificationFlow), and a verifier can always record a fail.
  def document_scope_errors
    found = {}
    if issuing_country && issuing_country != "US" && self.class::US_ONLY_DOCUMENT_TYPES.include?(document_type)
      found[:issuing_country] = I18n.t("knot.errors.us_only_document")
    end
    # The US issues no national identity card. A US card is a state ID card.
    found[:document_type] = I18n.t("knot.errors.no_us_national_id_card") if document_type == "national_id_card" && issuing_country == "US"
    found
  end

  # Every check except document_scope_errors.
  def basic_errors
    found = self.class::REQUIRED.select { |key| public_send(key).nil? }.index_with("is required")
    found[:issuing_country] = "must be a two-letter country code" if issuing_country && !issuing_country.match?(self.class::TWO_LETTERS)
    found[:document_type] = "is not a known document type" if document_type && Verification::DOCUMENT_TYPES.exclude?(document_type)
    found[:date_of_birth] = "is not a date" if date_of_birth == :invalid
    found[:national_id] = I18n.t("knot.errors.national_id_required") if national_id_missing?
    if state_scoped? && issuing_region.nil?
      found[:issuing_region] = I18n.t("knot.errors.issuing_region_required")
    elsif issuing_region && !issuing_region.match?(self.class::TWO_LETTERS)
      found[:issuing_region] = "must be a two-letter state code"
    end
    if country_of_birth.nil? && !country_of_birth_absent
      found[:country_of_birth] = I18n.t("knot.errors.country_of_birth_required")
    elsif country_of_birth && !country_of_birth.match?(self.class::TWO_LETTERS)
      found[:country_of_birth] = "must be a two-letter country code"
    end
    found
  end

  # The issuing country has a lifetime national number, the field is empty,
  # and the verifier did not confirm that the document does not show one.
  def national_id_missing?
    national_id.nil? && !national_id_absent && issuing_country.present? &&
      KnotSettings.lifetime_national_id_country?(issuing_country)
  end

  def us_driving_licence? = document_type == "driving_licence" && issuing_country == "US"

  # A US driving licence or a US state ID card: the state is required, and the
  # document digest includes it (see KnotHasher).
  def state_scoped? = issuing_country == "US" && self.class::STATE_SCOPED_DOCUMENT_TYPES.include?(document_type)

  def valid? = errors.empty?

  def inspect = "#<VerificationIdentifiers [FILTERED]>"

  def to_s = inspect

end
