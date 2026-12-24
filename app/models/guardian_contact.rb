# frozen_string_literal: true

# A parent or guardian of a member under 18, and whether they want the monthly
# report about the member (see MonthlyReports). A member can have several, each
# with their own email and their own choice.
#
# This is contact data, not consent: the proof of consent is GuardianConsent,
# and one granted consent is enough. A contact comes from the consent page, or
# from an admin (Admin::UserGuardianContactsController).
#
# `confirmed_at` says that someone who reads this inbox opened a link that
# Weave sent to it. A report says what a minor does, so an address that was
# only typed gets none (receives_reports?). A new address starts unconfirmed.
#
# `monthly_reports` is the guardian's choice. It starts as no.
# `reports_chosen_by` is the admin who changed it for them, or nil when the
# guardian did.
#
# The rows go with the consents: when the member turns 18
# (DataRetention::Sweeps) or the account is deleted.
# == Schema Information
#
# Table name: guardian_contacts
# Database name: primary
#
#  id                   :bigint           not null, primary key
#  asked_at             :datetime
#  confirmed_at         :datetime
#  email_ciphertext     :text
#  monthly_reports      :boolean          default(FALSE), not null
#  name_ciphertext      :text
#  reports_chosen_at    :datetime
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  added_by_id          :bigint
#  reports_chosen_by_id :bigint
#  user_id              :bigint           not null
#
# Indexes
#
#  index_guardian_contacts_on_added_by_id           (added_by_id)
#  index_guardian_contacts_on_reports_chosen_by_id  (reports_chosen_by_id)
#  index_guardian_contacts_on_user_id               (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (added_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (reports_chosen_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class GuardianContact < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :gctc

  MAX_PER_MEMBER = 4
  ASK_COOLDOWN = 10.minutes

  # Who changed the choice, and when. The history has no copy of the name or
  # the address, so a removed parent is really gone.
  has_paper_trail skip: [:name_ciphertext, :email_ciphertext]
  has_encrypted :name, :email

  belongs_to :user
  belongs_to :reports_chosen_by, class_name: "User", optional: true
  belongs_to :added_by, class_name: "User", optional: true

  before_validation :normalize_fields

  validates :name, presence: true, length: { maximum: 100 }
  validates :email, presence: true, length: { maximum: 254 }
  validates_email_format_of :email, allow_blank: true
  validate :email_not_a_weave_account, if: :email_changed?
  validate :email_not_listed_twice, if: :email_changed?
  validate :room_for_another, on: :create

  def confirmed? = confirmed_at.present?

  # Weave may mail this person about the member now. The consent can end and
  # the member can turn 18 at any time, so ask again before each email.
  def mailable? = user.present? && user.minor? && user.guardian_consent_granted?

  def receives_reports? = monthly_reports? && confirmed? && mailable?

  def ask_allowed? = asked_at.nil? || asked_at.before?(ASK_COOLDOWN.ago)

  # :on, :off, or :unanswered when nobody chose yet.
  def reports_state
    return :unanswered if reports_chosen_at.nil? || !confirmed?

    monthly_reports? ? :on : :off
  end

  private

  def normalize_fields
    self.name = name.to_s.strip.presence
    self.email = email.to_s.strip.downcase.presence
  end

  # The same rule as for the consent: a member's own second address, or another
  # member, is not their guardian.
  def email_not_a_weave_account
    return if email.blank?
    return unless User.exists?(email:) || EmailAddress.exists?(email:)

    errors.add(:email, "belongs to a Weave account. Use the parent or guardian's own email address.")
  end

  # Emails are encrypted, so Ruby compares them.
  def email_not_listed_twice
    return if email.blank? || user.nil?

    errors.add(:email, "is already on the list for this member.") if user.guardian_contacts.where.not(id:).any? { |other| other.email == email }
  end

  def room_for_another
    return if user.nil? || user.guardian_contacts.where.not(id:).count < MAX_PER_MEMBER

    errors.add(:base, "A member can have #{MAX_PER_MEMBER} parents or guardians on file.")
  end

end
