# frozen_string_literal: true

# One request to an app to end a member's session (see AppSessionCheck and
# CallRevokerJob). The public id is the event id: it is the same on each retry.
#
# `subject` and `email` are copies, so a call still goes out after the account
# is deleted. They are cleared when the call is done. `app_sign_in` is empty
# after an account deletion and for a test from the admin page. The row stays
# as a log until DataRetention::Sweeps removes it after KEEP.
# == Schema Information
#
# Table name: revoker_calls
# Database name: primary
#
#  id                     :bigint           not null, primary key
#  attempts               :integer          default(0), not null
#  email_ciphertext       :text
#  last_attempt_at        :datetime
#  reason                 :string           not null
#  response               :jsonb            not null
#  status                 :string           default("pending"), not null
#  subject                :string
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  app_sign_in_id         :bigint
#  application_revoker_id :bigint           not null
#
# Indexes
#
#  index_revoker_calls_on_app_sign_in_id_and_created_at          (app_sign_in_id,created_at)
#  index_revoker_calls_on_application_revoker_id_and_created_at  (application_revoker_id,created_at)
#  index_revoker_calls_on_created_at                             (created_at)
#  index_revoker_calls_one_pending_per_sign_in                   (app_sign_in_id) UNIQUE WHERE ((status)::text = 'pending'::text)
#
# Foreign Keys
#
#  fk_rails_...  (app_sign_in_id => app_sign_ins.id) ON DELETE => nullify
#  fk_rails_...  (application_revoker_id => application_revokers.id) ON DELETE => cascade
#
class RevokerCall < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :rvkcall

  KEEP = 30.days
  # What the app is told. Never the AppAccess reason: that can say that a
  # member is a minor or failed a check.
  REASONS = %w[access_removed account_inactive account_deleted test].freeze

  belongs_to :revoker, class_name: "ApplicationRevoker", foreign_key: :application_revoker_id, inverse_of: :calls
  belongs_to :app_sign_in, optional: true

  has_encrypted :email

  enum :status, {
    pending: "pending", delivered: "delivered", failed: "failed", cancelled: "cancelled"
  }, default: "pending", validate: true

  validates :reason, inclusion: { in: REASONS }
  validates :subject, presence: true, if: :pending?

  scope :expired, -> { where(created_at: ...KEEP.ago) }

  class << self
    # Queues a call for a sign-in. Returns nil when one is already pending:
    # the unique index allows one, and the savepoint keeps the caller's
    # transaction usable.
    def start(sign_in, reason:)
      user = sign_in.user
      application = sign_in.application
      call = transaction(requires_new: true) do
        create!(revoker: application.revoker, app_sign_in: sign_in, reason:, subject: sign_in.subject,
                email: (AppAccess.email_for(user, application) if sign_in.email_shared))
      end
      CallRevokerJob.perform_later(call)
      call
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    # A call for the admin's own account, so they can check the receiver.
    def start_test(revoker, user)
      call = create!(revoker:, reason: "test", subject: user.p_id)
      CallRevokerJob.perform_later(call)
      call
    end

  end

  # A sign-in after this call was made is a new session, so it stays open.
  def delivered!
    transaction do
      finish!("delivered")
      AppSignIn.open.where(id: app_sign_in_id).where(last_signed_in_at: ..created_at)
               .update_all(ended_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def finish!(status) = update!(status:, subject: nil, email: nil)

end
