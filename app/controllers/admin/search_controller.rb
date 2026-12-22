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
  LIMIT = 5

  def index
    query = params[:q].to_s.strip
    render json: query.length >= 2 ? results(query) : []
  end

  private

  def results(query)
    match = AdminPublicIdLookup.new(current_user, impersonating: impersonating?).find(query)
    return public_id_results(match) if match

    term = "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
    found = users(term)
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

  def users(term)
    Admin::UserPolicy::Scope.new(current_user, User).resolve
                            .where("first_name ILIKE :t OR last_name ILIKE :t OR email ILIKE :t OR p_id ILIKE :t", t: term)
                            .order(:first_name, :last_name).limit(LIMIT).to_a
  end

  def groups(term)
    Admin::RecordPolicy::Scope.new(current_user, Group).resolve
                              .where("name ILIKE :t OR slug ILIKE :t", t: term)
                              .order(:name).limit(LIMIT).map { |group| group_result(group) }
  end

  def applications(term)
    Admin::RecordPolicy::Scope.new(current_user, Doorkeeper::Application).resolve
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
    { type: "application", label: application.name, hint: application.uid, path: admin_oauth_application_path(application) }
  end

end
