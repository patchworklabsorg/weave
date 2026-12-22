# frozen_string_literal: true

# New backup codes in two steps: create shows a new set, and update puts it in
# place of the old one after the member saved it.
class BackupCodesController < ApplicationController
  include ManagesTwoFactor

  # Someone with only a passkey has no code to enter. They get this page when
  # two-factor sign-in is required, so the session has two factors.
  before_action :require_code, only: [:create], unless: -> { passkey_only? }

  def create
    show_backup_codes(User::BackupCode.generate_set!(current_user), replaces: true)
  end

  def update
    if TwoFactor.activate_backup_codes!(current_user)
      redirect_to two_factor_path, notice: "Your new backup codes are on. The old codes no longer work."
    else
      redirect_to two_factor_path, alert: "There are no new backup codes to turn on. Make new codes first."
    end
  end

  private

  def passkey_only? = !current_user.two_factor_on? && current_user.needs_second_factor?

end
