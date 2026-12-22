# frozen_string_literal: true

# One sign-in, from the first verified factor to the session.
#
# Every sign-in goes through an attempt: it collects the factors that the
# person verified, and open_session! makes the user_sessions row only when
# they are enough. For most members the first factor is enough and the attempt
# completes in the same request. A member with two-factor sign-in goes to
# LoginAttemptsController for the second one.
#
# The attempt starts when the first factor is verified, not when the email
# link is asked for: people often open the link in another browser than the
# one that asked. From there it belongs to one browser: a cookie holds a token,
# and the row holds its digest.
# == Schema Information
#
# Table name: login_attempts
# Database name: primary
#
#  id                     :bigint           not null, primary key
#  aasm_state             :string           default("incomplete"), not null
#  authentication_factors :jsonb            not null
#  browser_token_digest   :string           not null
#  expires_at             :datetime         not null
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  user_id                :bigint           not null
#  user_session_id        :bigint
#
# Indexes
#
#  index_login_attempts_on_user_id          (user_id)
#  index_login_attempts_on_user_session_id  (user_session_id)
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id)
#  fk_rails_...  (user_session_id => user_sessions.id) ON DELETE => nullify
#
class LoginAttempt < ApplicationRecord
  include AASM
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :login

  EXPIRATION = 15.minutes

  FIRST_FACTORS = %w[email password].freeze
  SECOND_FACTORS = %w[totp backup_code].freeze
  # A passkey needs the device and its PIN, fingerprint or face, so it is both.
  FULL_FACTORS = %w[passkey].freeze
  FACTORS = (FIRST_FACTORS + SECOND_FACTORS + FULL_FACTORS).freeze

  belongs_to :user
  belongs_to :user_session, class_name: "User::Session", optional: true

  # Set only on the instance that start! returns, for the cookie.
  attr_accessor :browser_token

  scope :open, -> { incomplete.where(expires_at: Time.current..) }

  aasm do
    state :incomplete, initial: true
    state :complete

    event :mark_complete do
      transitions from: :incomplete, to: :complete, guard: :enough_factors?
    end
  end

  class << self
    def start!(user, factor)
      token = SecureRandom.urlsafe_base64(32)
      attempt = new(user:, browser_token_digest: digest_for(token), expires_at: EXPIRATION.from_now)
      attempt.browser_token = token
      attempt.add_factor!(factor)
      attempt
    end

    def digest_for(token) = OpenSSL::Digest::SHA256.hexdigest(token.to_s)

  end

  def add_factor!(factor)
    raise ArgumentError, "unknown factor #{factor}" unless FACTORS.include?(factor.to_s)

    update!(authentication_factors: authentication_factors.merge(factor.to_s => Time.current.iso8601))
  end

  def factor?(*names) = authentication_factors.keys.intersect?(names.flatten)

  def two_factors? = factor?(FULL_FACTORS) || (factor?(FIRST_FACTORS) && factor?(SECOND_FACTORS))

  def enough_factors? = two_factors? || (factor?(FIRST_FACTORS) && !user.needs_second_factor?)

  def started_in_browser?(token)
    ActiveSupport::SecurityUtils.secure_compare(browser_token_digest, self.class.digest_for(token))
  end

  # Makes the session, once. Returns nil when the attempt is over, does not
  # have enough factors, or belongs to an account that can't sign in.
  def open_session!(**attributes)
    with_lock do
      next unless may_mark_complete? && expires_at.future? && user.can_authenticate?

      self.user_session = user.user_sessions.create!(second_factor_at: (Time.current if two_factors?), **attributes)
      mark_complete!
      user_session
    end
  end

end
