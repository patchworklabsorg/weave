# frozen_string_literal: true

# == Schema Information
#
# Table name: user_totps
# Database name: primary
#
#  id                :bigint           not null, primary key
#  last_used_at      :datetime
#  secret_ciphertext :text             not null
#  verified_at       :datetime
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  user_id           :bigint           not null
#
# Indexes
#
#  index_user_totps_on_user_id  (user_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id)
#
class User
  # The authenticator app of a member: a shared secret that makes a new
  # 6-digit code every 30 seconds (TOTP, RFC 6238).
  #
  # The row starts unverified, while the member scans the QR code. It counts
  # only after the member proves the app with a code (verified_at). A setup
  # that is not finished in SETUP_WINDOW must start again.
  class Totp < ApplicationRecord
    self.table_name = "user_totps"

    SETUP_WINDOW = 15.minutes
    # Seconds a code still works after (or before) its 30-second step, for a
    # slow typist and for a clock that is a little off.
    DRIFT = 15

    # The secret and the time step stay out of the versions. :secret too:
    # Lockbox adds it as an attribute, in plain text.
    has_paper_trail skip: [:secret, :secret_ciphertext, :last_used_at]
    has_encrypted :secret

    belongs_to :user

    scope :verified, -> { where.not(verified_at: nil) }

    before_validation(on: :create) { self.secret ||= ROTP::Base32.random }

    def verified? = verified_at.present?

    def setup_open? = !verified? && created_at > SETUP_WINDOW.ago

    # True when the code is right and was not used before. The row lock makes
    # the check and the update one step, so a code can't pass twice.
    def verify(code)
      with_lock do
        step = generator.verify(code.to_s, drift_behind: DRIFT, drift_ahead: DRIFT, after: last_used_at)
        update!(last_used_at: Time.zone.at(step)) if step
        step.present?
      end
    end

    # What the QR code holds.
    def provisioning_uri = generator.provisioning_uri(user.email)

    private

    def generator = ROTP::TOTP.new(secret, issuer: Weave.staging? ? "Weave staging" : "Weave")

  end

end
