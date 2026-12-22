# frozen_string_literal: true

module TwoFactorHelpers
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
