# frozen_string_literal: true

# The confirm text for removing a member from a group and for deleting a group.
# It lists what people lose (see GroupRemovalImpact). Apps that the viewer
# can't see are counted, never named, and so are the roles in them.
module GroupRemovalHelper
  def remove_member_confirm(membership, impact)
    loss = impact.for_user(membership.user_id)
    lines = removal_lines(impact, [loss])
    lines << "They lose the Code of Conduct waiver. They can't use most apps until they accept the Code of Conduct." if loss.code_of_conduct_waiver && impact.waiver_visible?
    lines << "Their own permission on this group stays. Only a superadmin can take it away." if impact.keeps_permission?(membership.user_id)

    ["Remove #{membership.user.full_name} from #{membership.group.name}?", lines.join("\n").presence].compact.join("\n\n")
  end

  def delete_group_confirm(group, impact)
    losses = impact.for_all
    lines = removal_lines(impact, losses, count_members: true)
    waivers = losses.count(&:code_of_conduct_waiver)
    lines << "Code of Conduct waiver lost: #{pluralize(waivers, 'member')}. They can't use most apps until they accept the Code of Conduct." if waivers.positive?

    ["Delete #{group.name}? All members will be removed from it.", lines.join("\n").presence].compact.join("\n\n")
  end

  private

  def removal_lines(impact, losses, count_members: false)
    [
      removal_line(impact, "App access lost", losses.flat_map(&:apps), count_members:, app: :itself, hidden: "app"),
      removal_line(impact, "App roles lost", losses.flat_map(&:app_roles), count_members:, app: :application, hidden: "app role") { |role| "#{role.name} in #{role.application.name}" },
      removal_line(impact, "Patch roles lost", losses.flat_map(&:patch_roles), count_members:) { |role| "#{role.name} in #{role.patch.name}" }
    ].compact
  end

  # `items` holds an app or a role once for each member who loses it. `app` is
  # the method that gives the app of an item. A patch role has none: a manager
  # is a member of the group, so they hold its patch roles too.
  def removal_line(impact, title, items, count_members:, app: nil, hidden: nil)
    return if items.empty?

    seen, unseen = items.tally.partition { |item, _| app.nil? || impact.app_visible?(item.public_send(app)) }
    names = seen.map do |item, members|
      name = block_given? ? yield(item) : item.name
      count_members ? "#{name} (#{pluralize(members, 'member')})" : name
    end
    names << "#{pluralize(unseen.size, hidden)} you can't see" if unseen.any?

    "#{title}: #{names.to_sentence}."
  end
end
