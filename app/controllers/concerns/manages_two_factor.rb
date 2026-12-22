# frozen_string_literal: true

# Shared by the pages that change two-factor sign-in (see TwoFactor).
module ManagesTwoFactor
  extend ActiveSupport::Concern

  CODE_ERRORS = {
    invalid: "That code isn't right, or it was already used. Try the next code from your app.",
    throttled: "Too many wrong codes. Wait 15 minutes, then try again.",
    expired: "The setup took too long. Start again.",
    already_on: "Two-factor sign-in is already on. If you did not save your backup codes, make new ones."
  }.freeze

  included do
    before_action :refuse_while_impersonating
  end

  private

  def refuse_while_impersonating
    return unless impersonating?

    redirect_to two_factor_path, alert: "You can't change two-factor sign-in while impersonating a user."
  end

  # A change to a working setup needs a code, so a borrowed session alone
  # can't take the second factor away.
  def require_code
    kind = TwoFactor.check(current_user, params[:otp_code]) if current_user.two_factor_on?
    return if %i[totp backup_code].include?(kind)

    redirect_to two_factor_path, alert: CODE_ERRORS.fetch(kind, "Two-factor sign-in is not on.")
  end

  # The codes are shown once, in this response, and nothing may keep it.
  def show_backup_codes(codes, replaces: false)
    @codes = codes
    @replaces = replaces
    response.headers["Cache-Control"] = "no-store"
    render "backup_codes/show"
  end

end
