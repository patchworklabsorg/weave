# frozen_string_literal: true

# Asks for fresh proof of identity before a sensitive action (docs/STEP_UP.md).
#
#   before_action -> { require_step_up(:remove_passkey, return_to: passkeys_path) }, only: :destroy
#
# The proof is on the session row, for one action. The member confirms at
# /step_up, goes back to return_to and does the action again. An action that
# cannot be undone calls consume_step_up! when it is done, so one proof is good
# for one of them.
module StepUpAuthenticatable
  extend ActiveSupport::Concern

  included do
    helper_method :step_up_required?
  end

  private

  def require_step_up(action, return_to:)
    # The session row is the admin's and the proof would be the member's.
    return refuse_step_up("You can't #{StepUp.fetch(action).purpose} while impersonating a user.", return_to) if impersonating?
    return unless step_up_required?(action)

    path = step_up_path(action_type: action, return_to: return_to)
    respond_to do |format|
      format.html { redirect_to path }
      format.json { render json: { error: "step_up_required", redirect_to: path }, status: :forbidden }
    end
  end

  def step_up_required?(action)
    !current_user_session&.recently_stepped_up?(for_action: StepUp.fetch(action).key)
  end

  def consume_step_up! = current_user_session.clear_step_up!

  def refuse_step_up(message, path)
    respond_to do |format|
      format.html { redirect_to path, alert: message }
      format.json { render json: { error: message }, status: :forbidden }
    end
  end
end
