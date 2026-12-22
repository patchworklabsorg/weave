# frozen_string_literal: true

# The digital ID path of verification (verification_method
# "digital_id_call"). An outside provider checks the member's ID in place of
# the upload and the pre-review. The live call follows as usual. Weave gets no
# image on this path.
#
# The first provider is Didit (DigitalIdProvider::Didit). It is on when its
# keys are configured. Then every member can choose the path. The
# digital_id_off flag takes it away, for one member, a group or everyone.
#
# A provider implements:
#
#   key                                   # "didit", stored on the attempt
#   name                                  # "Didit", shown to the member
#   start(verification, return_url:)      # a Session: the id and the URL the member opens
#   check(verification)                   # a Check: the state, and the Reading on a pass
#   delete(verification, keep_face_days:) # deletes the session and its data at the provider
#   erase_faces(reference)                # deletes the face templates that the provider kept for a person
#   form_action_origins                   # where start sends the member, for the content security policy
#   balance                               # a Balance: the credit that is left, or nil (see DigitalIdUsage)
#
# start, check and delete also take a GuardianConsent (see GuardianIdCheck).
#
# What the provider knows about the person (reference_for, metadata_for): the
# member's Weave ID, so the team finds a member in the provider's console,
# and the public id of the attempt. For a guardian: the public id of the
# consent, and the member's Weave ID. No name and no email.
#
# The duplicate face check (digital_id.face_template_days): when Weave
# deletes a session, the provider keeps a template of the face for this
# number of days. The template is numbers, not a photo. The provider
# compares each new face with the templates, and puts a check in its own
# review when the same face comes with a different name or birth date. The
# templates of a person are deleted when the account is deleted, and a
# guardian's when the consent is revoked or purged (EraseDigitalIdFacesJob).
#
# Weave stores the session id only. It reads the values from the ID (a
# Reading) from the provider when it needs them, and never stores them (see
# VerificationIdentifiers).
module DigitalIdProvider
  OFF_FLAG = :digital_id_off
  STATES = %i[pending approved declined review expired].freeze

  class NotConfigured < StandardError; end
  # The provider did not answer, or refused the request.
  class Error < StandardError; end

  Session = Data.define(:id, :url)

  # What the provider says about a session. reading is set only when the
  # state is :approved.
  Check = Data.define(:state, :reading)

  # The credit that Weave has at the provider. auto_refill is true when the
  # provider charges a card by itself to add credit.
  Balance = Data.define(:cents, :auto_refill)

  # The values the provider read from the ID. Weave never stores them.
  # document_type is one of Verification::DOCUMENT_TYPES or nil. The
  # countries are two letters. place_of_birth is the text on the ID, or nil.
  Reading = Data.define(:document_type, :issuing_country, :document_number, :national_id, :legal_name,
                        :date_of_birth, :issuing_region, :place_of_birth) do
    def inspect = "#<DigitalIdProvider::Reading [FILTERED]>"

    def to_s = inspect

    def us_driving_licence? = document_type == "driving_licence" && issuing_country == "US"

    # A US document that its state numbers: the Knot needs the state.
    def state_scoped? = issuing_country == "US" && VerificationIdentifiers::STATE_SCOPED_DOCUMENT_TYPES.include?(document_type)

    # A US driver's license, learner's permit or state ID with a US address:
    # the ID itself shows US residency (see ResidencyCheck::EVIDENCE_TYPES).
    def shows_us_residency?
      issuing_country == "US" && %w[driving_licence state_id_card].include?(document_type) && issuing_region.present?
    end

    # The country of the place of birth, two letters, when the text names it
    # without doubt: a country code or name ("ESP", "Germany",
    # "VERMONT, U.S.A."), or a US state on a US document. A city alone
    # ("Madrid") gives nil: a person must decide.
    def country_of_birth
      parts = place_of_birth.to_s.split(/[,\/]/).map { |part| part.delete(".").strip }.reject(&:empty?)
      parts.reverse_each do |part|
        us_state = ResidencyCheck::US_STATES.any? { |_code, name| name.to_s.casecmp?(part) }
        if us_state
          # "Georgia" is a state and a country, and ISO gives Puerto Rico and
          # the other territories their own code: a person decides.
          return nil if ISO3166::Country.find_country_by_any_name(part)
          return "US" if issuing_country == "US"

          next # a state name on another country's document
        end

        country = (ISO3166::Country.find_country_by_alpha3(part) if part.match?(/\A[A-Za-z]{3}\z/)) ||
                  ISO3166::Country.find_country_by_any_name(part)
        return country.alpha2 if country
      end
      nil
    end

  end

  class Base
    def key = raise(NotImplementedError)

    def ready? = true

    def name = raise(NotImplementedError)

    def start(_verification, return_url:) = raise(NotImplementedError)

    def check(_verification) = raise(NotImplementedError)

    def delete(_verification, keep_face_days: nil) = raise(NotImplementedError)

    # Deletes the face templates that the provider kept for the person with
    # this reference (see reference_for). A provider that keeps none does
    # nothing.
    def erase_faces(_reference) = true

    # The origins of the pages that the member is redirected to, for the
    # form-action rule of the content security policy.
    def form_action_origins = []

    # The credit that is left at the provider, or nil when the provider has
    # no such number.
    def balance = nil

  end

  class << self
    # Set an instance to force a provider (specs do). Without one, the
    # provider is Didit when its keys are configured.
    attr_writer :current

    def current = @current || (Didit.new if Didit.configured?)

    # The provider must also be able to tell Weave a result (Didit: the
    # webhook secret). Deleting sessions works without that.
    def available? = !current.nil? && current.ready?

    # The member can choose the path: a provider is on, the member does not
    # have the off flag, and the free credit of the month is not used up (when
    # block_at_limit is set, see DigitalIdUsage).
    def available_to?(user)
      available? && user.present? && !Flipper.enabled?(OFF_FLAG, user) && !DigitalIdUsage.blocked?
    end

    def fetch! = current || raise(NotConfigured, "No digital ID provider is configured")

    # The name of the person at the provider: one for each member, so the
    # provider knows that two attempts of one member are one person.
    def reference_for(subject)
      (subject.user&.p_id if subject.is_a?(Verification)) || subject.public_id
    end

    # What the team sees next to a session in the provider's console.
    def metadata_for(subject)
      case subject
      when Verification then { kind: "member", weave_id: subject.user&.p_id, attempt: subject.public_id }.compact
      when GuardianConsent then { kind: "guardian", member_weave_id: subject.user&.p_id, consent: subject.public_id }.compact
      else {}
      end
    end

    # Days that the provider keeps a face template after Weave deletes a
    # session. 0: the provider keeps nothing.
    def face_days = DigitalIdUsage.config.fetch(:face_template_days).to_i

    # Deletes the session of the attempt or the consent at the provider.
    # keep_face false also deletes each face template of the person.
    def delete_session(subject, keep_face: true)
      fetch!.delete(subject, keep_face_days: (face_days if keep_face && face_days.positive?))
    end

    # Deletes a session that no row points at, for example the loser of two
    # starts at the same time. Never a privacy erasure: that would also
    # delete the person's other templates. The session was never opened, so
    # it has no face to keep. Returns true. A failure is logged, not raised.
    def discard_session(session_id)
      delete_session(Struct.new(:digital_id_session_id).new(session_id), keep_face: true)
      true
    rescue => e
      Rails.logger.error("Digital ID session not discarded: #{e.message}")
      true
    end

  end
end
