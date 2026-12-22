# frozen_string_literal: true

# A member's own OAuth apps (see DeveloperApps and DeveloperAppPolicy).
class Developer::AppsController < Developer::BaseController
  before_action :set_app, only: [:show, :edit, :update, :destroy, :rotate_secret, :revoke_authorizations, :activity]

  def index
    authorize_app Doorkeeper::Application
    @apps = policy_scope(Doorkeeper::Application, policy_scope_class: DeveloperAppPolicy::Scope).order(created_at: :desc)
    @invitations = DeveloperAppCollaborator.pending_for(current_user).includes(:application, :invited_by).order(:invited_at)
  end

  def show
    load_show_data
  end

  def new
    @app = Doorkeeper::Application.new(scopes: "openid profile")
    authorize_app @app, :create?
  end

  def edit
  end

  def create
    authorize_app Doorkeeper::Application, :create?
    @app = DeveloperApps.create(owner: current_user, attributes: app_params)

    if @app.persisted?
      show_secret_once("The app was created.")
    else
      render :new, status: :unprocessable_content
    end
  end

  def update
    if DeveloperApps.update(@app, attributes: app_params)
      redirect_to developer_app_path(@app), notice: "The app was updated."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @app.destroy!
    redirect_to developer_apps_path, notice: "#{@app.name} was deleted.", status: :see_other
  end

  def rotate_secret
    return redirect_to(developer_app_path(@app), alert: "A public app has no client secret.") unless @app.confidential?

    DeveloperApps.rotate_secret!(@app)
    show_secret_once("The client secret was regenerated. The old one no longer works.")
  end

  def revoke_authorizations
    members = DeveloperApps.revoke_authorizations!(@app)
    redirect_to developer_app_path(@app), notice: "All authorizations were revoked. #{helpers.pluralize(members, 'member')} must authorize the app again."
  end

  def activity
    @entries = DeveloperAppActivity.new(@app).entries
  end

  private

  def set_app
    @app = find_app(params[:id])
    authorize_app @app
  end

  # Weave stores a hash of the secret, so this response is the only one that
  # can show it. Never redirect. no-store keeps it out of the caches.
  def show_secret_once(notice)
    @plaintext_secret = @app.plaintext_secret if @app.confidential?
    response.headers["Cache-Control"] = "no-store"
    flash.now[:notice] = @plaintext_secret ? "#{notice} Copy the client secret now. Weave shows it only once." : notice
    load_show_data
    render :show
  end

  def load_show_data
    @collaborators = @app.collaborators.current.includes(:user).order(:invited_at)
    @authorized_members = @app.access_tokens.where(revoked_at: nil).where.not(resource_owner_id: nil).distinct.count(:resource_owner_id)
  end

  def app_params = params.expect(app: [:name, :redirect_uri, :confidential, { scopes: [] }])

end
