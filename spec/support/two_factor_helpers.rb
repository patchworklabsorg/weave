# frozen_string_literal: true

module TwoFactorHelpers
  def self.finish_sign_in(user)
    session = user.user_sessions.order(:id).last
    session.update!(second_factor_at: Time.current) if session&.two_factor_setup_due?
  end

  # Gives the user a working authenticator app.
  def add_authenticator_app(user)
    user.create_totp!(verified_at: Time.current)
  end

  # The code the app shows now.
  def app_code(user) = ROTP::TOTP.new(user.reload.totp.secret).now
end

RSpec.configure do |config|
  config.include TwoFactorHelpers
end
