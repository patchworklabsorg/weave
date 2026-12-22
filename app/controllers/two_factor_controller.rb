# frozen_string_literal: true

# /profile/two_factor: the member's authenticator app and backup codes.
class TwoFactorController < ApplicationController
  def show
    @totp = current_user.totp if current_user.two_factor_on?
    @backup_codes_left = current_user.backup_codes.active.count
  end

end
