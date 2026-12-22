# frozen_string_literal: true

# Two-factor sign-in with an authenticator app (User::Totp) and backup codes
# (User::BackupCode). See docs/TWO_FACTOR.md.
#
# A member turns it on by adding an app. From then on an email link or a
# password is not enough to sign in: LoginAttempt asks for a code too. A
# passkey is two factors, so it still signs in alone.
#
# Every change ends in an email to the member.
module TwoFactor
  # Wrong codes for one user before Weave stops looking at codes for them,
  # wherever they are typed. A passkey still signs in.
  MAX_FAILURES = 5
  FAILURE_WINDOW = 15.minutes

  TOTP_CODE = /\A\d{6}\z/

  class << self
    # Checks a code from the app or a backup code, and uses it up. Returns
    # :totp or :backup_code, or :invalid or :throttled.
    def check(user, code)
      code = User::BackupCode.normalize(code)
      return :invalid if code.blank?

      limiter = AttemptLimiter.new("two-factor-attempts", user, max: MAX_FAILURES, window: FAILURE_WINDOW)
      # Checked first, so a refused code does not keep the window open.
      return :throttled if limiter.exhausted? || !limiter.reserve

      kind = match(user, code)
      return :invalid if kind.nil?

      limiter.clear
      notify(user, :backup_code_used) if kind == :backup_code
      kind
    end

    # Starts the setup of an app: a new secret that does not count yet.
    # Returns nil when an app is already on.
    def start_setup!(user)
      User::Totp.transaction do
        user.reload_totp&.lock!
        next if user.totp&.verified?

        user.totp&.destroy!
        user.create_totp!
      end
    end

    # Finishes the setup with a code from the app. Returns the first backup
    # codes, or the reason it did not work (:expired, :already_on, :invalid or
    # :throttled).
    #
    # The sessions that signed in with one factor end, so nobody stays signed
    # in without a code. The current one stays: it just proved the app.
    def finish_setup!(user, code, current_session:)
      # Only the app itself proves the app, never a backup code.
      return :invalid unless User::BackupCode.normalize(code).match?(TOTP_CODE)

      result = User::Totp.transaction do
        # Locked to the end, so a double submit or a setup that starts again
        # in another tab waits, and then sees what this one did.
        totp = User::Totp.lock.find_by(user:)
        next :already_on if totp&.verified?
        next :expired unless totp&.setup_open?

        kind = check(user, code)
        next kind unless kind == :totp

        user.totp.update!(verified_at: Time.current)
        current_session&.update!(second_factor_at: Time.current)
        end_one_factor_sessions(user)
        User::BackupCode.generate_set!(user, active: true)
      end
      notify(user, :app_added) if result.is_a?(Array)
      result
    end

    def activate_backup_codes!(user)
      User::BackupCode.activate_pending!(user).tap { |done| notify(user, :backup_codes_replaced) if done }
    end

    # Turns two-factor sign-in off. The caller has checked a code. An operator
    # also runs this from the console, for a member who lost everything (see
    # docs/TWO_FACTOR.md).
    def turn_off!(user)
      User::Totp.transaction do
        user.reload_totp&.destroy!
        user.backup_codes.delete_all
      end
      notify(user, :app_removed)
    end

    private

    # An unverified app counts here too, for finish_setup!. Sign-in never
    # comes here with one: it asks for a code only when the app is on.
    def match(user, code)
      case code
      when TOTP_CODE then :totp if user.reload_totp&.verify(code)
      when /\A[a-z0-9]{#{User::BackupCode::LENGTH}}\z/o
        :backup_code if user.backup_codes.active.find { |backup| backup.authenticate_code(code) }&.consume!
      end
    end

    def end_one_factor_sessions(user)
      user.user_sessions.not_expired.where(second_factor_at: nil).find_each do |session|
        session.update!(signed_out_at: Time.current, expiration_at: Time.current)
      end
    end

    def notify(user, change) = UserMailer.two_factor_changed(user, change.to_s).deliver_later

  end
end
