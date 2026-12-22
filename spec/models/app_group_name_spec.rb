# frozen_string_literal: true

require "rails_helper"

# == Schema Information
#
# Table name: app_group_names
# Database name: primary
#
#  id             :bigint           not null, primary key
#  claim_name     :string           not null
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  application_id :bigint           not null
#  group_id       :bigint           not null
#
# Indexes
#
#  index_app_group_names_on_application_id_and_claim_name  (application_id,claim_name) UNIQUE
#  index_app_group_names_on_application_id_and_group_id    (application_id,group_id) UNIQUE
#  index_app_group_names_on_group_id                       (group_id)
#
# Foreign Keys
#
#  fk_rails_...  (application_id => oauth_applications.id) ON DELETE => cascade
#  fk_rails_...  (group_id => groups.id) ON DELETE => cascade
#
RSpec.describe AppGroupName do
  let(:application) { create(:oauth_application) }
  let(:group) { create(:group) }

  it "allows a lowercase name that starts with a letter, once for each app" do
    named = ->(name, app = application) { described_class.new(application: app, group:, claim_name: name) }

    expect(%w[designers app_admin tier-2].map { |name| named.call(name).valid? }).to all(be(true))
    expect(["Designers", "2nd", "a b", "-x", ""].map { |name| named.call(name).valid? }).to all(be(false))

    described_class.create!(application:, group: create(:group), claim_name: "designers")
    expect(named.call("designers")).not_to be_valid
    expect(named.call("designers", create(:oauth_application))).to be_valid
  end

  it "stays while any link is left, and goes with the last one" do
    grant = create(:application_access_grant, application:, grantee: group)
    assignment = create(:application_role_assignment, role: create(:application_role, application:), assignee: group)
    described_class.create!(application:, group:, claim_name: "designers")

    grant.destroy!
    expect(described_class.count).to eq(1)
    assignment.destroy!
    expect(described_class.count).to eq(0)
  end

  it "goes with a deleted group" do
    create(:application_access_grant, application:, grantee: group)
    described_class.create!(application:, group:, claim_name: "designers")
    application.update!(uses_group_claim_names: true)

    group.destroy!

    expect(described_class.count).to eq(0)
  end
end
