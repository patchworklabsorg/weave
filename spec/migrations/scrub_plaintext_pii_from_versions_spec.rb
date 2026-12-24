# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261224170000_scrub_plaintext_pii_from_versions")

# The data migration: versions from before the encryption lose the plain-text
# values and keep everything else.
RSpec.describe ScrubPlaintextPiiFromVersions do
  let(:user) { create(:user, :verified) }

  def migrate = ActiveRecord::Migration.suppress_messages { described_class.new.migrate(:up) }

  def version(item_type, object)
    PaperTrail::Version.create!(item_type:, item_id: user.id, event: "update", whodunnit: "7", object: PaperTrail.serializer.dump(object))
  end

  def stored(version) = PaperTrail.serializer.load(version.reload.object)

  it "removes the plain-text values of each model and keeps the rest of the version" do
    kept = { "id" => 5, "user_id" => user.id, "first_name" => "Ada: \"L\"", "note" => "line one\nline two", "phone_number_ciphertext" => "abc=" }
    rows = {
      "User"            => { "email" => "ada@patchworklabs.org", "phone_number" => "+1802", "slack_phone" => "802\n555", "birthday" => "2001-02-03", "slack_birthday" => nil },
      "EmailAddress"    => { "email" => "ada@patchworklabs.org" },
      "GuardianConsent" => { "guardian_name" => "Grace", "guardian_email" => "grace@example.org", "signed_name" => "Grace" }
    }.map { |item_type, secrets| version(item_type, kept.merge(secrets, "updated_at" => "2026-01-01")) }

    migrate

    rows.each do |row|
      expect(stored(row)).to eq(kept.merge("updated_at" => "2026-01-01"))
      expect(row).to have_attributes(event: "update", whodunnit: "7")
    end
  end

  it "keeps the stored format, so the deletion pipeline still finds a version by its owner" do
    kept = { "id" => 5, "user_id" => user.id, "is_primary" => false }
    row = version("EmailAddress", kept.merge("email" => "ada@patchworklabs.org"))

    migrate

    expect(row.reload.object).to eq(PaperTrail.serializer.dump(kept))
    expect(PaperTrail::Version.where(item_type: "EmailAddress").where_object(user_id: user.id)).to include(row)
  end

  it "leaves versions without these values, without an object and of other models alone" do
    rows = [
      version("User", { "id" => 5, "email_ciphertext" => "abc=" }),
      PaperTrail::Version.create!(item_type: "User", item_id: user.id, event: "create"),
      version("DeveloperAppCollaborator", { "id" => 5, "email" => "kept" })
    ]

    expect { migrate }.not_to(change { rows.map { |row| row.reload.attributes } })
  end
end
