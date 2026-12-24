# frozen_string_literal: true

# PaperTrail versions from before the encryption (User, EmailAddress) and from
# before GuardianConsent skipped its encrypted fields hold the values in plain
# text. This removes those keys and keeps the rest of each version: who changed
# what, and when.
#
# It edits the YAML tree and loads no object, so a class that no longer exists
# can't stop it.
class ScrubPlaintextPiiFromVersions < ActiveRecord::Migration[8.1]
  KEYS = {
    "User"            => %w[email phone_number slack_phone birthday slack_birthday],
    "EmailAddress"    => %w[email],
    "GuardianConsent" => %w[guardian_name guardian_email signed_name]
  }.freeze

  class MigrationVersion < ActiveRecord::Base
    self.table_name = "versions"

  end

  def up
    KEYS.each do |item_type, keys|
      MigrationVersion.where(item_type:).where.not(object: nil).find_each do |version|
        version.update_columns(object: without(keys, version.object))
      end
    end
  end

  # The values are only in the backup, and nothing reads them.
  def down; end

  private

  def without(keys, yaml)
    stream = Psych.parse_stream(yaml)
    attributes = stream.children.first.root
    removed, kept = attributes.children.each_slice(2).partition { |key, _| keys.include?(key.value) }
    return yaml if removed.empty?

    attributes.children.replace(kept.flatten(1))
    stream.to_yaml
  end

end
