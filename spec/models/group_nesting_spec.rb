# frozen_string_literal: true

require "rails_helper"

# == Schema Information
#
# Table name: group_nestings
# Database name: primary
#
#  id              :bigint           not null, primary key
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  child_group_id  :bigint           not null
#  created_by_id   :bigint
#  parent_group_id :bigint           not null
#
# Indexes
#
#  index_group_nestings_on_child_group_id_and_parent_group_id  (child_group_id,parent_group_id) UNIQUE
#  index_group_nestings_on_created_by_id                       (created_by_id)
#  index_group_nestings_on_parent_group_id                     (parent_group_id)
#
# Foreign Keys
#
#  fk_rails_...  (child_group_id => groups.id) ON DELETE => cascade
#  fk_rails_...  (created_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (parent_group_id => groups.id) ON DELETE => cascade
#
RSpec.describe GroupNesting do
  def nesting(child, parent) = described_class.new(child_group: child, parent_group: parent)

  let(:team) { create(:group, :team) }
  let(:access) { create(:group) }
  let(:system) { create(:group, :system) }

  it "allows a team in a team, a team in an access group and an access group in an access group" do
    expect(nesting(team, create(:group, :team))).to be_valid
    expect(nesting(team, access)).to be_valid
    expect(nesting(access, create(:group))).to be_valid
    expect(nesting(system, access)).to be_valid
  end

  it "refuses an access group in a team, anything in a system group, and the same pair twice" do
    expect(nesting(access, team)).not_to be_valid
    expect(nesting(system, team)).not_to be_valid
    expect(nesting(team, system)).not_to be_valid
    nesting(team, access).save!
    expect(nesting(team, access)).not_to be_valid
  end

  it "keeps the purpose of a group in line with its nestings" do
    inner = create(:group)
    nesting(inner, access).save!
    parent_team = create(:group, :team)
    nesting(team, parent_team).save!

    expect(access.update(purpose: "team")).to be(false)
    expect(team.update(purpose: "access")).to be(false)
    expect(parent_team.update(purpose: "access")).to be(true)
  end
end
