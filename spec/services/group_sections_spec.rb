# frozen_string_literal: true

require "rails_helper"

RSpec.describe GroupSections do
  subject(:sections) { described_class.new(Group.order(:name)).to_a.to_h { |section| [section.title, section.groups.map(&:name)] } }

  let(:figma) { create(:application_access_grant, grantee: create(:group, name: "Figma Users")).application.tap { |app| app.update!(name: "Figma") } }
  let(:role) { create(:application_role).tap { |role| role.application.update!(name: "Archive") } }

  it "puts a group in the section of each app that grants it access or a role" do
    both = create(:group, name: "Both")
    create(:application_access_grant, application: figma, grantee: both)
    create(:application_role_assignment, role:, assignee: both)

    expect(sections).to eq("Archive" => ["Both"], "Figma" => ["Both", "Figma Users"])
  end

  it "puts an access group with the app of the group above it" do
    figma
    GroupNesting.create!(parent_group: Group.find_by!(name: "Figma Users"), child_group: create(:group, name: "Contract Designers"))

    expect(sections).to eq("Figma" => ["Contract Designers", "Figma Users"])
  end

  it "keeps teams, unused access groups and system groups apart from the apps" do
    create(:group, :team, name: "Design")
    create(:group, name: "Beta Testers")
    create(:application_access_grant, application: figma, grantee: create(:group, :system, name: "Staff"))

    expect(sections.to_a).to eq([["Teams", ["Design"]], ["Figma", ["Figma Users"]],
                                 ["Access groups with no app", ["Beta Testers"]], ["System groups", ["Staff"]]])
  end
end
