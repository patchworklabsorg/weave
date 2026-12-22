# frozen_string_literal: true

# /profile/two_factor: the member's authenticator app and backup codes.
class TwoFactorController < ApplicationController
  def show
    @totp = current_user.totp if current_user.two_factor_on?
    @backup_codes_left = current_user.backup_codes.active.count
    @setup_due = current_user_session&.two_factor_setup_due?
  end

  # /admin, for an admin who must set up two-factor sign-in first (see
  # config/routes.rb).
  def required
    store_return_path
    redirect_to two_factor_path
  end

  private

  def two_factor_setup_page? = true

end
