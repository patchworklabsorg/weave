# frozen_string_literal: true

# The choice behind the "stop these emails" link of a monthly report. The link
# has a signed token and needs no account, so it works for a guardian and for a
# partner too. It does not expire: people unsubscribe from old emails.
#
# The token of a guardian names their address by digest. When an admin corrects
# the address, the links sent to the old one stop working.
class ReportPreference
  KINDS = %w[guardian member reviewer partner].freeze

  attr_reader :kind, :contact, :user, :email_digest

  def self.for_contact(contact) = new(kind: "guardian", contact:)

  def self.for_user(user, kind) = new(kind:, user:)

  def self.for_partner(email) = new(kind: "partner", email_digest: ReportOptOut.digest(email))

  # An admin's report has no such link: there is nobody else to read it.
  def self.for_email(report_email)
    case report_email.kind
    when "guardian" then for_contact(report_email.guardian_contact)
    when "partner" then for_partner(report_email.to)
    when "member", "reviewer" then for_user(report_email.user, report_email.kind)
    end
  end

  # nil when the token is not ours, or its subject is gone.
  def self.find(token)
    data = verifier.verified(token.to_s)
    return unless data.is_a?(Hash)

    kind, id, digest = data.values_at("kind", "id", "digest")
    case kind
    when "guardian"
      contact = GuardianContact.find_by(id:)
      for_contact(contact) if contact && ReportOptOut.digest(contact.email) == digest
    when "partner" then new(kind:, email_digest: digest)
    when "member", "reviewer"
      user = User.for_weave_id(id)
      for_user(user, kind) if user
    end
  end

  def self.verifier
    @verifier ||= ActiveSupport::MessageVerifier.new(
      Rails.application.key_generator.generate_key("report preference link", 32), digest: "SHA256", serializer: JSON, url_safe: true
    )
  end

  def initialize(kind:, contact: nil, user: nil, email_digest: nil)
    @kind = kind.to_s
    @contact = contact
    @user = user
    @email_digest = email_digest
  end

  def token
    data = { "kind" => kind }
    case kind
    when "guardian" then data.merge!("id" => contact.id, "digest" => ReportOptOut.digest(contact.email))
    when "partner" then data["digest"] = email_digest
    else
      data["id"] = user.p_id
    end
    self.class.verifier.generate(data)
  end

  # The member that a guardian's report is about.
  def member = contact&.user

  def on?
    return contact.monthly_reports? && contact.confirmed? if contact

    !ReportOptOut.out?(kind, **subject)
  end

  def set!(on)
    contact ? GuardianContacts.choose(contact, reports: on) : ReportOptOut.set!(kind, out: !on, **subject)
  end

  # A guardian can say yes only while Weave may write to them about the member.
  def can_turn_on? = contact.nil? || contact.mailable?

  private

  def subject = user ? { user: } : { email_digest: }

end
