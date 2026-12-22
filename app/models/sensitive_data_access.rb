# frozen_string_literal: true

# One time that staff saw a member's sensitive details: the legal name,
# birthday, phone number, guardian contact, and session locations. The person
# who looked is `admin` (an admin, or an identity team member).
#
# - Manual: an admin breaks the glass on the user page with a reason. That
#   admin then sees the details of that member for WINDOW.
# - Automatic: a routine review page shows the details as part of the work
#   (ROUTINE_REASONS). It is recorded, but it does not open the user page.
#
# The member sees the time and the reason on their account page, not who
# looked. Rows are append-only, and they go with the member's account.
#
# Stored ID images have a stricter process: see BreakGlass.
# == Schema Information
#
# Table name: sensitive_data_accesses
# Database name: primary
#
#  id         :bigint           not null, primary key
#  automatic  :boolean          default(FALSE), not null
#  reason     :text             not null
#  created_at :datetime         not null
#  admin_id   :bigint
#  user_id    :bigint           not null
#
# Indexes
#
#  index_sensitive_data_accesses_on_admin_id                (admin_id)
#  index_sensitive_data_accesses_on_user_id_and_created_at  (user_id,created_at)
#
# Foreign Keys
#
#  fk_rails_...  (admin_id => users.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class SensitiveDataAccess < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :sda

  WINDOW = 24.hours
  REASON_LENGTH = (10..500)
  ROUTINE_REASONS = {
    identity_verification: "Identity verification review",
    guardian_consent: "Guardian consent check"
  }.freeze

  belongs_to :user
  belongs_to :admin, class_name: "User", optional: true

  normalizes :reason, with: ->(reason) { reason.strip }

  validates :admin, presence: true, on: :create
  validates :reason, length: { in: REASON_LENGTH }

  scope :recent_first, -> { order(created_at: :desc, id: :desc) }
  scope :manual, -> { where(automatic: false) }
  scope :current, -> { where(created_at: WINDOW.ago..) }

  # The manual access that lets this admin see the member's details now.
  def self.open_for(admin:, user:)
    manual.current.where(admin:, user:).recent_first.first
  end

  # Records that a routine review page shows these members' details to the
  # admin. Once per member and reason in each WINDOW, so a page reload does
  # not fill the list. Nobody's look at their own details is recorded.
  def self.record_routine!(admin:, users:, reason:)
    reason = ROUTINE_REASONS.fetch(reason)
    user_ids = Array(users).map(&:id).uniq - [admin.id]
    user_ids -= current.where(automatic: true, admin:, reason:, user_id: user_ids).pluck(:user_id)
    transaction { user_ids.each { |user_id| create!(user_id:, admin:, reason:, automatic: true) } }
  end

  def readonly? = persisted?

  def expires_at = created_at + WINDOW

end
