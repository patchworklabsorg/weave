# frozen_string_literal: true

# The sections of the group list in the admin panel. One app can have many
# access groups, so each app gets its own section and the list stays short.
#
# A manual group that several apps use is in the section of each of them. A
# system group is only in the system section, whichever apps use it.
class GroupSections
  # `folded` sections start closed on the page.
  Section = Data.define(:title, :groups, :folded)

  def initialize(groups)
    @system, manual = groups.partition(&:system?)
    @teams, @access = manual.partition(&:purpose_team?)
  end

  def to_a
    [
      section("Teams", @teams),
      *app_sections,
      section("Access groups with no app", @access.reject { |group| linked_ids.include?(group.id) }),
      section("System groups", @system, folded: true)
    ].reject { |section| section.groups.empty? }
  end

  private

  def section(title, groups, folded: false) = Section.new(title:, groups:, folded:)

  def app_sections
    names = Doorkeeper::Application.where(id: group_ids_by_app.keys).pluck(:id, :name)
    names.sort_by { |id, name| [name.downcase, id] }.map do |id, name|
      section(name, @access.select { |group| group_ids_by_app[id].include?(group.id) }, folded: true)
    end
  end

  def linked_ids = @linked_ids ||= group_ids_by_app.values.reduce(Set.new, :|)

  # { app id => ids of the groups that an access grant or a role of it names }
  def group_ids_by_app
    @group_ids_by_app ||= begin
      ids = @access.map(&:id)
      granted = ApplicationAccessGrant.where(grantee_type: "Group", grantee_id: ids).pluck(:application_id, :grantee_id)
      assigned = ApplicationRoleAssignment.joins(:role).where(assignee_type: "Group", assignee_id: ids)
                                          .pluck("application_roles.application_id", :assignee_id)
      (granted + assigned).group_by(&:first).transform_values { |pairs| pairs.to_set(&:last) }
    end
  end

end
