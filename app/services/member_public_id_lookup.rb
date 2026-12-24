# frozen_string_literal: true

# Finds the member page for a pasted public id: the member's own account, a
# group they can see, or an app they develop or own. PublicIdsController asks
# it after AdminPublicIdLookup, which answers for the admin pages.
#
# Each rule is the policy of the page it leads to, so a path is never a dead
# end. An id the member may not open gives nil, like an id that does not exist.
class MemberPublicIdLookup
  include Rails.application.routes.url_helpers

  def initialize(viewer)
    @viewer = viewer
  end

  # The path for the id, or nil.
  def find(public_id)
    raw = public_id.to_s.strip
    id = raw.downcase
    return profile_path if own_account?(raw)

    case id.split(EncodedIds.configuration.separator, 2).first
    when "grp" then group_page(Group.find_by_public_id(id))
    when "app" then application_page(Doorkeeper::Application.find_by_public_id(id))
    end
  end

  private

  # By public id or by Weave ID, also the old Weave ID of an account that was
  # merged into this one.
  def own_account?(value)
    return true if value.downcase == @viewer.public_id

    weave_id = value.upcase
    weave_id.match?(User.p_id_format) && User.for_weave_id(weave_id) == @viewer
  end

  def group_page(group)
    group_path(group) if group && GroupPolicy.new(@viewer, group).show?
  end

  # The people who build an app get its developer page. The people who decide
  # which groups open it get the access page.
  def application_page(application)
    return unless application
    return developer_app_path(application) if DeveloperAppPolicy.new(@viewer, application).show?

    app_access_path(application) if AppAccessPolicy.new(@viewer, application).show?
  end

end
