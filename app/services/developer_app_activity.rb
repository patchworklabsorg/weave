# frozen_string_literal: true

# The activity log of an OAuth app for its developers: the PaperTrail versions
# of the app and of its collaborators, newest first.
#
# It names only the people who manage the app. Everyone else who changed it is
# "A Weave admin".
class DeveloperAppActivity
  LIMIT = 50

  Entry = Data.define(:at, :actor, :text)

  FIELDS = { "name" => "name", "redirect_uri" => "redirect URIs", "confidential" => "type", "trust_level" => "trust level" }.freeze

  def initialize(application)
    @application = application
  end

  def entries
    people = @application.collaborators.includes(:user).index_by(&:id)
    names = people.values.filter_map(&:user).push(@application.owner).compact.to_h { |user| [user.id.to_s, user.full_name] }

    # A version holds the app before the change. The state after it is in the
    # version that follows, or is the app as it is now.
    after = @application.attributes
    versions(people.keys).map do |version|
      if version.item_type == "DeveloperAppCollaborator"
        text = collaborator_text(version, people[version.item_id])
      else
        before = version.object && PaperTrail.serializer.load(version.object)
        text = app_text(version, before, after)
        after = before
      end
      Entry.new(at: version.created_at, actor: actor(version, names), text:)
    end
  end

  private

  def versions(collaborator_ids)
    PaperTrail::Version.where(item_type: @application.class.polymorphic_name, item_id: @application.id)
                       .or(PaperTrail::Version.where(item_type: "DeveloperAppCollaborator", item_id: collaborator_ids))
                       .reorder(id: :desc).limit(LIMIT).to_a
  end

  # An admin who impersonates a member is the actor of the version.
  def actor(version, names)
    return "Deleted account" if version.whodunnit.nil?

    names.fetch(version.whodunnit, "A Weave admin")
  end

  def app_text(version, before, after)
    case version.event
    when "create" then "made the app"
    when "rotate_secret" then "regenerated the client secret"
    when "revoke_authorizations" then "revoked all authorizations"
    else "changed #{changes(before, after).to_sentence}"
    end
  end

  def changes(before, after)
    changed = before.keys.reject { |key| before[key] == after[key] }

    list = changed.filter_map { |key| "the #{FIELDS[key]}" if FIELDS.key?(key) }
    list << scopes_change(before["scopes"], after["scopes"]) if changed.include?("scopes")
    list << "the admin settings" if (changed - FIELDS.keys - ["scopes"]).any?
    list.presence || ["the app"]
  end

  def scopes_change(before, after)
    before = before.to_s.split
    after = after.to_s.split
    parts = []
    parts << "added #{(after - before).to_sentence}" if (after - before).any?
    parts << "removed #{(before - after).to_sentence}" if (before - after).any?
    parts.any? ? "the scopes (#{parts.join(', ')})" : "the order of the scopes"
  end

  def collaborator_text(version, collaborator)
    email = collaborator.email
    case version.event
    when "invite" then "invited #{email}"
    when "reinvite" then "invited #{email} again"
    when "accept" then "accepted the invitation to #{email}"
    when "decline" then "declined the invitation to #{email}"
    when "cancel" then "cancelled the invitation to #{email}"
    when "remove" then version.whodunnit == collaborator.user_id.to_s ? "left the app" : "removed #{email}"
    else "changed the collaborator #{email}"
    end
  end

end
