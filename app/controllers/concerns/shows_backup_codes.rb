# frozen_string_literal: true

# Shows a new set of backup codes. They are shown once, in this response, and
# nothing may keep it.
module ShowsBackupCodes
  extend ActiveSupport::Concern

  private

  def show_backup_codes(codes, replaces: false)
    @codes = codes
    @replaces = replaces
    # A required setup interrupted a page. Go back to it.
    @next_path = take_return_path || two_factor_path unless replaces
    response.headers["Cache-Control"] = "no-store"
    render "backup_codes/show"
  end

end
