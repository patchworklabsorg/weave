# frozen_string_literal: true

# Live results for the ⌘K command bar. A public id (AdminPublicIdLookup) gives
# the one record it names; any other text gives the users, groups and OAuth
# apps that match, within what this admin may open (app/policies/admin). JSON
# only. The shape is the Patchwork standard for a command bar search endpoint
# (see internal-docs design/components.md): a flat list of
# { type, label, hint, path }.
#
# For a Selvage moderator, each user found also gives an "Open in Selvage"
# action (see SelvageLink).
class Admin::SearchController < Admin::BaseController
  include CommandBarEndpoint

  before_action { authorize :page, :search? }

  LIMIT = 5

  def index
    query = params[:q].to_s.strip
    render json: query.length >= 2 ? results(query) : []
  end

  private

  # Admin::BaseController refuses by redirecting, which is right for a page and
  # wrong here: cross-origin a redirect is opaque, so the bar in Krater cannot
  # read it and reports that Weave did not answer. A member who is signed in
  # but is not an admin gets the same empty list as an admin whose policy says
  # no, so neither the bar nor the person can tell "not allowed" from "nothing
  # matched".
  #
  # Signed out is different and is handled before this, by
  # ApplicationController#authenticate_user!, which already answers 401 for
  # JSON. The bar turns that into "Sign in to Weave to search it".
  def require_admin
    return if current_user&.admin?

    command_bar_not_authorized
  end

  def user_not_authorized(_error) = command_bar_not_authorized

  def results(query)
    match = AdminPublicIdLookup.new(current_user, impersonating: impersonating?).find(query)
    return public_id_results(match) if match

    term = "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
    found = users(query)
    found.map { |user| user_result(user) } + selvage_results(found) + groups(term) + applications(term)
  end

  def public_id_results(match)
    record = match.record
    case record
    when User then [user_result(record), *selvage_results([record])]
    when Group then [group_result(record)]
    when Doorkeeper::Application then [application_result(record)]
    else [{ type: "record", label: "#{match.noun}: #{match.name}", hint: record.public_id, path: match.path }]
    end
  end

  def users(query)
    policy_scope(User).search(query).order(:first_name, :last_name).limit(LIMIT).to_a
  end

  def groups(term)
    policy_scope(Group).where("name ILIKE :t OR slug ILIKE :t", t: term)
                       .order(:name).limit(LIMIT).map { |group| group_result(group) }
  end

  def applications(term)
    policy_scope(Doorkeeper::Application).includes(:saml_service_provider)
                                         .where("name ILIKE :t OR uid ILIKE :t", t: term)
                                         .order(:name).limit(LIMIT).map { |application| application_result(application) }
  end

  def user_result(user)
    { type: "user", label: user.full_name, hint: "#{user.email} · #{user.p_id}", path: admin_user_path(user) }
  end

  def selvage_results(users)
    return [] unless SelvageLink.visible_to?(current_user)

    users.filter_map do |user|
      url = SelvageLink.url_for(user)
      { type: "selvage", label: "Open #{user.full_name} in Selvage", hint: user.p_id, path: url } if url
    end
  end

  def group_result(group)
    { type: "group", label: group.name, hint: group.slug, path: admin_group_path(group) }
  end

  def application_result(application)
    hint = application.saml? ? "SAML" : application.uid
    { type: "application", label: application.name, hint:, path: admin_oauth_application_path(application) }
  end

end
