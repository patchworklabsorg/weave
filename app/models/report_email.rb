# frozen_string_literal: true

# One monthly report to one person (see MonthlyReports). The app names the
# report with a `reference`, and the unique index on it is what stops a second
# email when the app asks again.
#
#   queued -> sending -> sent
#                     -> failed    (the mail provider refused it)
#          -> skipped              (the person may not get it any more)
#
# The content can say what a minor does, so it is encrypted, and it is deleted
# as soon as the email leaves the queue. The row stays for KEEP, without it.
# == Schema Information
#
# Table name: report_emails
# Database name: primary
#
#  id                  :bigint           not null, primary key
#  content_ciphertext  :text
#  kind                :string           not null
#  recipient_key       :string           not null
#  reference           :string           not null
#  sent_at             :datetime
#  status              :string           default("queued"), not null
#  to_ciphertext       :text
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  application_id      :bigint           not null
#  guardian_contact_id :bigint
#  user_id             :bigint
#
# Indexes
#
#  index_report_emails_on_created_at               (created_at)
#  index_report_emails_on_guardian_contact_id      (guardian_contact_id)
#  index_report_emails_on_reference_and_recipient  (application_id,reference,recipient_key) UNIQUE
#  index_report_emails_on_user_id                  (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (application_id => oauth_applications.id) ON DELETE => cascade
#  fk_rails_...  (guardian_contact_id => guardian_contacts.id) ON DELETE => cascade
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class ReportEmail < ApplicationRecord
  KINDS = %w[member guardian reviewer admin partner].freeze
  STATUSES = %w[queued sending sent failed skipped].freeze
  # Longer than a year, so a late retry of an old month still finds its row.
  KEEP = 400.days

  has_encrypted :to
  has_encrypted :content, type: :json

  belongs_to :application, class_name: "Doorkeeper::Application"
  belongs_to :user, optional: true
  belongs_to :guardian_contact, optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }
  validates :reference, presence: true, length: { maximum: 200 }

  scope :expired, -> { where(created_at: ...KEEP.ago) }

  # Takes the row for one worker. Returns false when another has it, or it is
  # done.
  def claim!
    claimed = self.class.where(id:, status: "queued").update_all(status: "sending", updated_at: Time.current) == 1 # rubocop:disable Rails/SkipsModelValidations
    reload if claimed
    claimed
  end

  # The mail provider asked to slow down, so it did not take the email.
  def release! = update!(status: "queued")

  def finish!(status) = update!(status:, content: nil, to: nil, sent_at: (Time.current if status == "sent"))

end
