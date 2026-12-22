# frozen_string_literal: true

require "rails_helper"

# The policies behind the admin command bar search (app/policies/admin).
RSpec.describe "Admin policies" do # rubocop:disable RSpec/DescribeClass
  let!(:people) { User.roles.keys.flat_map { |role| create_list(:user, 2, role:) } }

  describe Admin::UserPolicy do
    it "scopes to exactly the users that show? allows, for every role" do
      people.each do |viewer|
        allowed = people.select { |person| described_class.new(viewer, person).show? }
        expect(described_class::Scope.new(viewer, User).resolve).to match_array(allowed), viewer.role
      end
    end

    it "hides peers and superiors, and shows nobody to a member" do
      admin = people.find { |person| person.role == "admin" }
      member = people.find { |person| person.role == "user" }

      expect(described_class::Scope.new(admin, User).resolve.map(&:role).tally).to eq("user" => 2, "admin" => 1)
      expect(described_class::Scope.new(member, User).resolve).to be_empty
      expect(described_class::Scope.new(nil, User).resolve).to be_empty
    end
  end

  describe Admin::RecordPolicy do
    it "allows admins and above only" do
      expect(people.select { |person| described_class.new(person, build(:group)).show? }.map(&:role).uniq).to eq(%w[admin superadmin owner])
      expect(described_class.new(nil, build(:group)).show?).to be(false)
    end
  end
end
