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
    people = @application.collaborators.index_by(&:id)
    names = names_of(people)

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
      Entry.new(at: version.created_at, actor: actor(version, names, people), text:)
    end
  end

  private

  def versions(collaborator_ids)
    PaperTrail::Version.where(item_type: @application.class.polymorphic_name, item_id: @application.id)
                       .or(PaperTrail::Version.where(item_type: "DeveloperAppCollaborator", item_id: collaborator_ids))
                       .reorder(id: :desc).limit(LIMIT).to_a
  end

  # The owner and everyone who was ever a collaborator, by account id. An
  # invitation loses its user when the owner invites the person again, so the
  # "accept" versions tell who that was.
  def names_of(people)
    accepted = PaperTrail::Version.where(item_type: "DeveloperAppCollaborator", item_id: people.keys, event: "accept").distinct.pluck(:whodunnit)
    ids = [@application.owner_id, *people.values.map(&:user_id), *accepted].compact.map(&:to_i).uniq
    names = User.where(id: ids).to_h { |user| [user.id.to_s, user.full_name] }
    # A version keeps the id of an account that was merged into another one.
    AccountMerge.completed.where(survivor_id: ids).pluck(:merged_user_id, :survivor_id).each do |merged_id, survivor_id|
      names[merged_id.to_s] = names[survivor_id.to_s]
    end
    names
  end

  # A person who declined is known to the owner by the address only.
  def actor(version, names, people)
    return "Deleted account" if version.whodunnit.nil?
    return names.fetch(version.whodunnit, people[version.item_id].email) if version.event == "decline"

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
    before = version.object ? PaperTrail.serializer.load(version.object) : {}
    case version.event
    when "invite" then "invited #{email}"
    when "reinvite" then "invited #{email} again"
    when "accept" then "accepted the invitation to #{email}"
    when "decline" then "declined the invitation to #{email}"
    when "cancel" then "cancelled the invitation to #{email}"
    when "remove" then version.whodunnit == before["user_id"].to_s ? "left the app" : "removed #{email}"
    else "changed the collaborator #{email}"
    end
  end

end
