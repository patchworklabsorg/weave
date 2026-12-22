# frozen_string_literal: true

# The session revoker of an OAuth app and its call log (see
# docs/SESSION_REVOKERS.md). Any admin can look. Only a superadmin can change
# it or send a test, because a call sends member data out of Weave.
class Admin::OauthApplicationRevokersController < Admin::BaseController
  CALLS_SHOWN = 20

  before_action :set_application
  before_action :require_superadmin, except: [:show]
  before_action :require_saved_revoker, only: [:destroy, :test, :rotate_secret]
  before_action :require_webhook, only: [:rotate_secret]

  def show
    load_calls
  end

  # Creates the revoker too: an app has at most one.
  def update
    @revoker.assign_attributes(revoker_params)
    return render_page(status: :unprocessable_content) unless @revoker.save

    if @revoker.saved_change_to_secret_ciphertext? && @revoker.secret
      show_secret_once("The session revoker was saved. Copy the signing secret now. Weave shows it only once.")
    else
      redirect_to admin_oauth_application_revoker_path(@application), notice: "The session revoker was saved."
    end
  end

  def destroy
    @revoker.destroy!
    redirect_to admin_oauth_application_path(@application, anchor: "revoker"),
                notice: "The session revoker was removed with its call log."
  end

  def test
    unless AppSessionCheck.enabled?
      return redirect_to(admin_oauth_application_revoker_path(@application), alert: "Session revokers are off. Turn on the session_revokers flag first.")
    end

    RevokerCall.start_test(@revoker, current_user)
    redirect_to admin_oauth_application_revoker_path(@application),
                notice: "The test call was queued. Reload the page to see the result in the call log."
  end

  def rotate_secret
    @revoker.rotate_secret!
    show_secret_once("The signing secret was rotated. Copy it now. Weave shows it only once.")
  end

  private

  def set_application
    @application = Doorkeeper::Application.find_by_public_param!(params[:oauth_application_id])
    set_keyboard_shortcut(:back, admin_oauth_application_path(@application))
    @revoker = @application.revoker || ApplicationRevoker.new(application: @application)
  end

  def require_superadmin
    return if current_user.superadmin?

    redirect_to admin_oauth_application_revoker_path(@application), alert: "Only a superadmin can change a session revoker."
  end

  def require_saved_revoker
    return if @revoker.persisted?

    redirect_to admin_oauth_application_revoker_path(@application), alert: "This app has no session revoker."
  end

  def require_webhook
    return if @revoker.webhook?

    redirect_to admin_oauth_application_revoker_path(@application), alert: "Back-Channel Logout has no signing secret."
  end

  # Rendered in this response only, and kept out of every cache.
  def show_secret_once(notice)
    @plaintext_secret = @revoker.secret
    response.headers["Cache-Control"] = "no-store"
    flash.now[:notice] = notice
    render_page
  end

  def render_page(status: :ok)
    load_calls
    render :show, status:
  end

  def load_calls
    @calls = @revoker.calls.includes(app_sign_in: :user).order(created_at: :desc).limit(CALLS_SHOWN)
  end

  def revoker_params
    params.require(:revoker).permit(:adapter, :url)
  end

end
