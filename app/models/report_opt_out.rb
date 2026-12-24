# frozen_string_literal: true

# A person who does not want one kind of monthly report (see MonthlyReports).
# A member or a reviewer has a `user`. A partner has no Weave account, so the
# row keeps only a keyed digest of the address (ReportOptOut.digest).
#
# A guardian is not here: their choice is GuardianContact#monthly_reports.
# == Schema Information
#
# Table name: report_opt_outs
# Database name: primary
#
#  id           :bigint           not null, primary key
#  email_digest :string
#  kind         :string           not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  user_id      :bigint
#
# Indexes
#
#  index_report_opt_outs_on_email_digest_and_kind  (email_digest,kind) UNIQUE
#  index_report_opt_outs_on_user_id_and_kind       (user_id,kind) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class ReportOptOut < ApplicationRecord
  KINDS = %w[member reviewer partner].freeze

  belongs_to :user, optional: true

  validates :kind, inclusion: { in: KINDS }

  class << self
    def digest(email)
      key = Rails.application.key_generator.generate_key("report opt-out email", 32)
      OpenSSL::HMAC.hexdigest("SHA256", key, email.to_s.strip.downcase)
    end

    # subject: { user: } or { email_digest: }
    def out?(kind, **subject) = exists?(kind: kind.to_s, **subject)

    def set!(kind, out:, **subject)
      return where(kind: kind.to_s, **subject).delete_all unless out

      create_or_find_by!(kind: kind.to_s, **subject)
    end

  end

end
