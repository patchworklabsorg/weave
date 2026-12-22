# frozen_string_literal: true

# What the two records that link a group to an app have in common: an access
# grant and a role assignment. The model defines #linked_group (nil for a
# user) and #linked_application.
module LinksGroupToApp
  extend ActiveSupport::Concern

  included do
    validate :group_is_for_access, if: :linked_group
    validate :group_has_a_claim_name, on: :create, if: -> { linked_group && linked_application }
    after_destroy :remove_unused_claim_name, if: -> { linked_group && linked_application }
  end

  private

  # Apps link only to access groups, so a change to a team can't change what
  # an app sees (see Group).
  def group_is_for_access
    return if Group.access_for_link?(linked_group.id)

    errors.add(:base, "#{linked_group.name} is a team. Apps use only access groups")
  end

  # The row lock makes a new link wait for a change of the switch, and the
  # other way around.
  def group_has_a_claim_name
    uses_names = Doorkeeper::Application.lock("FOR SHARE").where(id: linked_application.id).pick(:uses_group_claim_names)
    return if !uses_names || AppGroupName.exists?(application_id: linked_application.id, group_id: linked_group.id)

    errors.add(:base, "#{linked_application.name} uses its own group names, so #{linked_group.name} needs one")
  end

  def remove_unused_claim_name
    return if AppAccess.linked_groups(linked_application).exists?(id: linked_group.id)

    AppGroupName.where(application_id: linked_application.id, group_id: linked_group.id).find_each(&:destroy!)
  end

end
