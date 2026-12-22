# frozen_string_literal: true

class Admin::OauthApplicationsController < Admin::BaseController
  keyboard_hint :list, only: :index

  before_action :set_application, only: [:show, :edit, :update, :destroy, :regenerate_secret, :access_policy, :code_of_conduct, :guardian_consent, :email_domains, :verification, :access_request_group, :trust_level]
  before_action { authorize @application || Doorkeeper::Application }

  helper_method :allowed_scopes

  def index
    @applications = policy_scope(Doorkeeper::Application).order(created_at: :desc)
    return if params[:search].blank?

    term = "%#{Doorkeeper::Application.sanitize_sql_like(params[:search].to_s.strip)}%"
    @applications = @applications.where("name ILIKE :t OR uid ILIKE :t OR redirect_uri ILIKE :t", t: term)
  end

  def show
    load_show_data
  end

  def new
    @application = Doorkeeper::Application.new
  end

  def create
    @application = Doorkeeper::Application.new
    assign_application_params

    if scopes_left? && @application.save
      show_secret_once(["The OAuth application was created. Copy the client secret now. Weave shows it only once.", locked_scopes_notice].compact.join(" "))
    else
      show_submitted_scopes
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    # The lock keeps a scope that someone else saves at the same time, and
    # checks the scopes against the current trust level.
    saved = @application.with_lock do
      assign_application_params
      scopes_left? && @application.save
    end

    if saved
      redirect_to admin_oauth_application_path(@application), notice: ["The OAuth application was updated.", locked_scopes_notice].compact.join(" ")
    else
      show_submitted_scopes
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @application.destroy
    redirect_to admin_oauth_applications_path, notice: "The OAuth application was deleted."
  end

  # Weave stores client secrets hashed (hash_application_secrets), so the
  # plaintext exists only in memory right after it is generated. Render it in
  # this response; never redirect, and never show the stored value, which is
  # the hash and does not work as a secret.
  def regenerate_secret
    unless @application.confidential?
      return redirect_to(admin_oauth_application_path(@application), alert: "A public app has no client secret.")
    end

    Rails.logger.info "Regenerating secret for application #{@application.id}"
    @application.renew_secret

    if @application.save
      @application.record_event!("rotate_secret")
      Rails.logger.info "Secret regenerated for application #{@application.id}"
      show_secret_once("Client secret regenerated. Copy it now: Weave shows it only once. Update the app with it.")
    else
      Rails.logger.error "Failed to save regenerated secret for application #{@application.id}: #{@application.errors.full_messages}"
      redirect_to admin_oauth_application_path(@application),
                  alert: "Failed to regenerate secret: #{@application.errors.full_messages.join(', ')}"
    end
  end

  # Opens an app to everyone or limits it to its access grants (see AppAccess).
  # Superadmin only: this decides who can sign in to the app.
  def access_policy
    policy = params.require(:access_policy)
    unless %w[everyone restricted].include?(policy)
      return redirect_to(admin_oauth_application_path(@application), alert: "Unknown access policy.")
    end

    @application.update!(access_policy: policy)
    RevokeLostAppAccessJob.perform_later(application_id: @application.id) if policy == "restricted"
    redirect_to admin_oauth_application_path(@application),
                notice: policy == "restricted" ? "Only users with an access grant can use this app now." : "Everyone can use this app now."
  end

  # Opts an app out of the code-of-conduct requirement, or back in (see
  # AppAccess). Superadmin only: this decides who can sign in to the app.
  def code_of_conduct
    required = ActiveModel::Type::Boolean.new.cast(params.require(:required))
    @application.update!(requires_code_of_conduct: required)
    RevokeLostAppAccessJob.perform_later(application_id: @application.id) if required
    redirect_to admin_oauth_application_path(@application),
                notice: required ? "This app now requires the Code of Conduct." : "This app no longer requires the Code of Conduct."
  end

  # Opts an app out of the guardian consent requirement for members under 18,
  # or back in (see AppAccess). Superadmin only, like #code_of_conduct.
  def guardian_consent
    required = ActiveModel::Type::Boolean.new.cast(params.require(:required))
    @application.update!(requires_guardian_consent: required)
    RevokeLostAppAccessJob.perform_later(application_id: @application.id) if required
    redirect_to admin_oauth_application_path(@application),
                notice: required ? "Members under 18 now need guardian consent to use this app." : "Members under 18 can now use this app without guardian consent."
  end

  # Sets the domains the app's `email` claim must come from (see
  # AppAccess.email_for). Google Workspace needs this. Superadmin only: users
  # without an address on these domains lose access.
  def email_domains
    domains = params[:email_domains].to_s.split(/[\s,]+/).map { |domain| domain.strip.downcase.delete_prefix("@") }.compact_blank.uniq
    invalid = domains.grep_v(/\A[a-z0-9-]+(\.[a-z0-9-]+)+\z/)
    if invalid.any?
      return redirect_to(admin_oauth_application_path(@application), alert: "#{invalid.to_sentence} is not a domain.")
    end

    @application.update!(email_domains: domains)
    RevokeLostAppAccessJob.perform_later(application_id: @application.id) if domains.any?
    redirect_to admin_oauth_application_path(@application),
                notice: domains.any? ? "The email claim now comes from #{domains.to_sentence}." : "The email claim is the primary address again."
  end

  # Opts an app in to identity verification, or out (see AppAccess). Only
  # apps that give program resources should require it. Superadmin only, like
  # #code_of_conduct.
  def verification
    required = ActiveModel::Type::Boolean.new.cast(params.require(:required))
    @application.update!(requires_verification: required)
    RevokeLostAppAccessJob.perform_later(application_id: @application.id) if required
    redirect_to admin_oauth_application_path(@application),
                notice: required ? "Only verified members can use this app now." : "This app no longer requires identity verification."
  end

  # Moves an app between internal and third-party (see OauthApplicationTrust).
  # Superadmin only: an internal app may have any scope. A third-party app may
  # hold only some scopes, and a token keeps the scopes it was issued with, so
  # that move revokes every token.
  def trust_level
    updated = @application.with_lock do
      changed = @application.trust_level != params[:trust_level]
      @application.update(trust_level: params.require(:trust_level)).tap do |saved|
        OauthAuthorizations.revoke_all!(@application) if saved && changed && @application.third_party?
      end
    end
    if updated
      redirect_to admin_oauth_application_path(@application),
                  notice: trust_level_notice
    else
      redirect_to admin_oauth_application_path(@application), alert: "#{@application.errors.full_messages.to_sentence}."
    end
  end

  # Names the group that an approved access request adds members to, or stops
  # taking requests (see AccessRequests). Superadmin only: approving a request
  # gives access to the app.
  def access_request_group
    group_id = params[:group_id].presence
    group = group_id && Group.find_by_public_param(group_id)
    if group_id && group.nil?
      return redirect_to(admin_oauth_application_path(@application, anchor: "access"), alert: "Unknown group.")
    end

    if @application.update(access_request_group: group)
      redirect_to admin_oauth_application_path(@application, anchor: "access"),
                  notice: group ? "Members can now ask for access. Managers of #{group.name} decide." : "This app no longer takes access requests."
    else
      redirect_to admin_oauth_application_path(@application, anchor: "access"), alert: @application.errors.full_messages.to_sentence
    end
  end

  private

  def trust_level_notice
    return "This app is now a third-party app. Members must authorize it again." if @application.third_party?
    return "This app is now an internal app." if @application.owner_id.nil?

    "This app is now an internal app. Its developers still have the client secret: regenerate it before you add scopes."
  end

  # Renders the show page with the new plaintext secret. no-store keeps it
  # out of the browser and proxy caches.
  def show_secret_once(notice)
    @plaintext_secret = @application.plaintext_secret if @application.confidential?
    response.headers["Cache-Control"] = "no-store"
    flash.now[:notice] = notice
    load_show_data
    render :show
  end

  def load_show_data
    @access_grants = ApplicationAccessGrant.for_application(@application).includes(:grantee).order(:grantee_type, :created_at)
    @grantable_groups = Group.purpose_access.where.not(id: @access_grants.select { |grant| grant.grantee_type == "Group" }.map(&:grantee_id)).order(:name)
    @roles = ApplicationRole.for_application(@application).includes(assignments: :assignee).order(:key)
    @groups = Group.purpose_access.order(:name)
    @request_groups = AppAccess.linked_groups(@application).manual.where(waives_code_of_conduct: false, waives_slack: false).order(:name)
    @revoker = @application.revoker
    @last_revoker_call = @revoker&.last_call
    @pending_request_count = @application.access_requests.pending.count
  end

  # Assigns the form. The editor changes only the scopes that
  # Admin::OauthApplicationPolicy#allowed_scopes gives them. The others are locked:
  # one that the app has stays, and one that it does not have is not added.
  def assign_application_params
    attributes = application_params
    if attributes.key?(:scopes)
      @submitted_scopes = attributes[:scopes].to_s.split.uniq
      existing = @application.scopes.to_a
      # A scope that the server does not know (a typo, or one that Weave
      # dropped) is not locked: the editor can remove it.
      allowed = allowed_scopes | (existing - Doorkeeper.config.scopes.to_a.map(&:to_s))
      attributes[:scopes] = OauthAppScopes.merge_edit(submitted: @submitted_scopes, existing:, allowed:).join(" ")
      @locked_scopes = ((@submitted_scopes - existing) | (existing - @submitted_scopes)) - allowed
    end
    @application.assign_attributes(attributes)
  end

  def allowed_scopes = policy(@application).allowed_scopes

  # Doorkeeper lets an app with an empty scopes field ask for every user scope.
  # So a form whose scopes are all refused is an error: to save it with none
  # would give the app more than the form asked for.
  def scopes_left?
    return true if @submitted_scopes.blank? || @application.scopes.any?

    @application.errors.add(:scopes, "can't be set to #{@submitted_scopes.to_sentence}: unknown, or not yours to change")
    false
  end

  # A form with an error shows what the editor typed, not the merged scopes. An
  # empty field would save as "every user scope" on the next submit.
  def show_submitted_scopes
    @application.scopes = @submitted_scopes.join(" ") if @submitted_scopes
  end

  # Names the scopes that the form tried to change and could not.
  def locked_scopes_notice
    "These scopes did not change, because they are unknown or not yours to change: #{@locked_scopes.to_sentence}." if @locked_scopes.present?
  end

  # Finds the app by its public id only. A numeric database id is a 404.
  def set_application
    @application = Doorkeeper::Application.find_by_public_param!(params[:id])
  end

  # Only a superadmin links an app to a patch: introspection names the patch,
  # and a resource server such as Quilt may trust it to tell which patch calls.
  def application_params
    permitted = [:name, :redirect_uri, :scopes, :confidential,
                 :show_in_launcher, :launch_url, :launcher_icon_url, :launcher_description]
    permitted << :patch_id if policy(@application || Doorkeeper::Application).link_patch?
    params.require(:doorkeeper_application).permit(*permitted)
  end

  def refusal(query)
    message = case query
              when :destroy? then "Only an owner can delete an app."
              when :regenerate_secret? then "Only a superadmin can regenerate a client secret."
              else "Only a superadmin can change who can use an app."
              end
    [admin_oauth_application_path(@application), message]
  end

end
