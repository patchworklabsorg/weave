# frozen_string_literal: true

# The digital ID path of verification (verification_method
# "digital_id_call"). An outside provider checks the member's ID in place of
# the upload and the pre-review. The live call follows as usual. Weave gets no
# image on this path.
#
# The first provider is Didit (DigitalIdProvider::Didit). It is on when its
# keys are configured. A member can choose the path when the provider is on
# and the member has the digital_id_verification flag.
#
# A provider implements:
#
#   key                                   # "didit", stored on the attempt
#   name                                  # "Didit", shown to the member
#   start(verification, return_url:)      # a Session: the id and the URL the member opens
#   check(verification)                   # a Check: the state, and the Reading on a pass
#   delete(verification)                  # deletes the session and its data at the provider
#   form_action_origins                   # where start sends the member, for the content security policy
#
# Weave stores the session id only. It reads the values from the ID (a
# Reading) from the provider when it needs them, and never stores them (see
# VerificationIdentifiers).
module DigitalIdProvider
  FLAG = :digital_id_verification
  STATES = %i[pending approved declined review expired].freeze

  class NotConfigured < StandardError; end
  # The provider did not answer, or refused the request.
  class Error < StandardError; end

  Session = Data.define(:id, :url)

  # What the provider says about a session. reading is set only when the
  # state is :approved.
  Check = Data.define(:state, :reading)

  # The values the provider read from the ID. Weave never stores them.
  # document_type is one of Verification::DOCUMENT_TYPES or nil. The
  # countries are two letters. place_of_birth is the text on the ID, or nil.
  Reading = Data.define(:document_type, :issuing_country, :document_number, :national_id, :legal_name,
                        :date_of_birth, :issuing_region, :place_of_birth) do
    def inspect = "#<DigitalIdProvider::Reading [FILTERED]>"

    def to_s = inspect

    def us_driving_licence? = document_type == "driving_licence" && issuing_country == "US"

  end

  class Base
    def key = raise(NotImplementedError)

    def name = raise(NotImplementedError)

    def start(_verification, return_url:) = raise(NotImplementedError)

    def check(_verification) = raise(NotImplementedError)

    def delete(_verification) = raise(NotImplementedError)

    # The origins of the pages that the member is redirected to, for the
    # form-action rule of the content security policy.
    def form_action_origins = []

  end

  class << self
    # Set an instance to force a provider (specs do). Without one, the
    # provider is Didit when its keys are configured.
    attr_writer :current

    def current = @current || (Didit.new if Didit.configured?)

    def available? = !current.nil?

    # The member can choose the path: a provider is on, the member has the
    # flag, and the free credit of the month is not used up (when
    # block_at_limit is set, see DigitalIdUsage).
    def available_to?(user)
      available? && user.present? && Flipper.enabled?(FLAG, user) && !DigitalIdUsage.blocked?
    end

    def fetch! = current || raise(NotConfigured, "No digital ID provider is configured")

  end
end
