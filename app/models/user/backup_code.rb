# frozen_string_literal: true

# == Schema Information
#
# Table name: user_backup_codes
# Database name: primary
#
#  id           :bigint           not null, primary key
#  activated_at :datetime
#  code_digest  :string           not null
#  used_at      :datetime
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  user_id      :bigint           not null
#
# Indexes
#
#  index_user_backup_codes_on_user_id  (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id)
#
class User
  # A single-use code that stands in for the authenticator app, for a member
  # who lost it. Only a bcrypt digest is stored, so a set can be shown once:
  # when it is made.
  #
  # The first set works at once. A set that replaces another one waits
  # (activated_at is empty) until the member confirms that they saved it, and
  # the old set works until then.
  class BackupCode < ApplicationRecord
    self.table_name = "user_backup_codes"

    SET_SIZE = 10
    LENGTH = 10
    # No 0/o or 1/l/i, which look alike on paper.
    ALPHABET = (("a".."z").to_a + ("2".."9").to_a - %w[i l o]).freeze

    has_secure_password :code, validations: false

    belongs_to :user

    scope :active, -> { where(used_at: nil).where.not(activated_at: nil) }
    scope :pending, -> { where(activated_at: nil) }

    class << self
      # Makes a new set and returns the plain codes.
      def generate_set!(user)
        plain = Array.new(SET_SIZE) { Array.new(LENGTH) { ALPHABET.sample(random: SecureRandom) }.join }
        transaction do
          user.backup_codes.pending.delete_all
          activated_at = (Time.current unless user.backup_codes.active.exists?)
          plain.each { |code| user.backup_codes.create!(code:, activated_at:) }
        end
        plain.map { |code| code.scan(/.{5}/).join("-") }
      end

      # Puts the waiting set in place of the old one. False when none waits.
      def activate_pending!(user)
        transaction do
          pending_ids = user.backup_codes.pending.lock.ids
          next false if pending_ids.empty?

          user.backup_codes.where.not(id: pending_ids).delete_all
          where(id: pending_ids).update_all(activated_at: Time.current, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
          true
        end
      end

      def normalize(value) = value.to_s.downcase.gsub(/[^a-z0-9]/, "")

    end

    # Atomic claim, like User::MagicLink#consume!: only one request can use
    # the code.
    def consume!
      self.class.active.where(id:).update_all(used_at: Time.current, updated_at: Time.current) == 1 # rubocop:disable Rails/SkipsModelValidations
    end

  end

end
