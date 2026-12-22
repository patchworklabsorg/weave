# frozen_string_literal: true

# New backup codes in two steps: create shows a new set, and update puts it in
# place of the old one after the member saved it.
class BackupCodesController < ApplicationController
  include ManagesTwoFactor

  before_action :require_fresh_proof, only: [:create]

  def create
    codes = User::BackupCode.generate_set!(current_user)
    consume_step_up! if passkey_only?
    show_backup_codes(codes, replaces: true)
  end

  def update
    if TwoFactor.activate_backup_codes!(current_user)
      redirect_to two_factor_path, notice: "Your new backup codes are on. The old codes no longer work."
    else
      redirect_to two_factor_path, alert: "There are no new backup codes to turn on. Make new codes first."
    end
  end

  private

  # Someone with only a passkey may have no code to enter, so they confirm with
  # the passkey.
  def require_fresh_proof
    passkey_only? ? require_step_up(:new_backup_codes, return_to: two_factor_path) : require_code
  end

  def passkey_only? = !current_user.two_factor_on? && current_user.needs_second_factor?

end
