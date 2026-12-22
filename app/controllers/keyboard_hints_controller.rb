# frozen_string_literal: true

# "Got it" on the keyboard hints strip (see KeyboardHints). Outside /admin,
# because the identity area shows the strip to people who are not admins.
class KeyboardHintsController < ApplicationController
  def update
    names = Array(params[:names]).map(&:to_s) & KeyboardHints::HINTS.keys.map(&:to_s)
    # An impersonating admin saw the hint, not the member. No version, webhook
    # or updated_at: this is not a change to the member's profile.
    unless impersonating?
      current_user.update_column(:seen_keyboard_hints, current_user.seen_keyboard_hints | names) # rubocop:disable Rails/SkipsModelValidations
    end
    head :no_content
  end

end
