# frozen_string_literal: true

# New backup codes in two steps: create shows a new set, and update puts it in
# place of the old one after the member saved it.
class BackupCodesController < ApplicationController
  include ManagesTwoFactor

  before_action :require_code, only: [:create]

  def create
    codes = User::BackupCode.generate_set!(current_user)
    show_backup_codes(codes, replaces: current_user.backup_codes.pending.exists?)
  end

  def update
    if TwoFactor.activate_backup_codes!(current_user)
      redirect_to two_factor_path, notice: "Your new backup codes are on. The old codes no longer work."
    else
      redirect_to two_factor_path, alert: "There are no new backup codes to turn on. Make new codes first."
    end
  end

end
