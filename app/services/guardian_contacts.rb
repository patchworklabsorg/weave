# frozen_string_literal: true

# The parents and guardians on file for a member under 18, and their choice
# about the monthly report (see GuardianContact).
#
#   guardian consents (from_consent) -> their own contact, with their choice
#   guardian or admin adds another (add) -> Weave emails that person a link
#   -> they say yes or no on the page (choose)
#
# A guardian who consented before the reports existed has a contact with no
# choice. They get no report until they say yes.
module GuardianContacts
  Result = Data.define(:contact, :errors) do
    def success? = errors.empty?
  end

  class << self
    # The guardian who consented. From the link, the inbox is proven, and
    # `reports` is their choice (nil when they were not asked). An offline
    # consent proves no inbox. Returns nil when the contact can't be saved: that
    # must not stop a consent.
    def from_consent(consent, reports: nil)
      user = consent.user
      return if user.nil?

      contact = find(user, consent.guardian_email) || user.guardian_contacts.new(email: consent.guardian_email, added_by: consent.recorded_by)
      contact.name = consent.signed_name.presence || consent.guardian_name
      contact.confirmed_at ||= Time.current unless consent.offline?
      contact.assign_attributes(monthly_reports: reports, reports_chosen_at: Time.current, reports_chosen_by: nil) unless reports.nil?
      return contact if contact.save

      Rails.logger.warn("Guardian contact not saved for consent #{consent.public_id}: #{contact.errors.attribute_names.join(', ')}")
      nil
    end

    # by: the admin, or nil when another guardian added them.
    def add(user, name:, email:, by: nil)
      contact = user.guardian_contacts.new(name:, email:, added_by: by)
      return failure(contact) unless contact.save

      ask(contact)
      Result.new(contact:, errors: {})
    end

    # An admin corrects the name or the address. A new address is not proven,
    # so its reader is asked again.
    def update(contact, name:, email:)
      contact.assign_attributes(name:, email:)
      new_address = contact.email.to_s.strip.downcase != contact.email_was
      contact.assign_attributes(confirmed_at: nil, monthly_reports: false, reports_chosen_at: nil, reports_chosen_by: nil, asked_at: nil) if new_address
      return failure(contact) unless contact.save

      ask(contact) if new_address
      Result.new(contact:, errors: {})
    end

    # by: the admin who changes it for the guardian. Without one the guardian
    # chose from a link in their email, which proves the inbox.
    # An admin can always turn the report off, and on only for a proven inbox.
    def choose(contact, reports:, by: nil)
      return false if by && reports && !contact.confirmed?

      contact.confirmed_at ||= Time.current if by.nil?
      contact.update(monthly_reports: reports, reports_chosen_at: Time.current, reports_chosen_by: by)
    end

    # Emails the link to the page where they choose. False inside the cooldown,
    # or when Weave may not mail them about the member.
    def ask(contact)
      return false unless contact.mailable? && contact.ask_allowed?

      contact.update!(asked_at: Time.current)
      GuardianContactMailer.ask(contact).deliver_later
      true
    end

    # Consent is given now, so contacts that an admin added before it can be asked.
    def ask_waiting(user)
      user.guardian_contacts.where(asked_at: nil, reports_chosen_at: nil).find_each { |contact| ask(contact) }
    end

    # Emails are encrypted, so Ruby compares them.
    def find(user, email)
      email = email.to_s.strip.downcase
      user.guardian_contacts.find { |contact| contact.email == email }
    end

    private

    def failure(contact) = Result.new(contact:, errors: contact.errors.to_hash(true).transform_values(&:first))

  end
end
