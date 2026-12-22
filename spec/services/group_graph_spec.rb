# frozen_string_literal: true

require "rails_helper"

RSpec.describe GroupGraph do
  let(:user) { create(:user, :verified) }
  let(:design) { create(:group, :team, name: "Design") }
  let(:product) { create(:group, :team, name: "Product") }
  let(:figma) { create(:group, name: "Figma Users") }

  def nest(child, parent) = GroupNesting.create!(child_group: child, parent_group: parent)

  def rows(for_user = user)
    EffectiveGroupMembership.where(user: for_user, group: Group.manual).to_h { |row| [row.group.slug, [row.direct, row.expires_at]] }
  end

  def chain(length)
    groups = create_list(:group, length)
    groups.each_cons(2) { |child, parent| nest(child, parent) }
    groups
  end

  # The tables always match a rebuild from nothing.
  after { expect(described_class.rebuild_all!).to be_empty } # rubocop:disable RSpec/ExpectInHook

  describe "members" do
    before do
      nest(design, product)
      nest(product, figma)
    end

    it "counts a member of a child in every group above it, and never below" do
      create(:group_membership, group: design, user:)
      boss = create(:user, :verified)
      create(:group_membership, group: product, user: boss)

      expect(rows).to eq("design" => [true, nil], "product" => [false, nil], "figma-users" => [false, nil])
      expect(rows(boss)).to eq("product" => [true, nil], "figma-users" => [false, nil])
      expect(user.groups.manual).to contain_exactly(design)
      expect(user.effective_groups.manual).to contain_exactly(design, product, figma)
    end

    it "takes the members along when a nesting starts and ends" do
      create(:group_membership, group: design, user:)
      GroupNesting.find_by!(child_group: product).destroy!
      expect(rows.keys).to contain_exactly("design", "product")

      nest(design, figma)
      expect(rows.keys).to contain_exactly("design", "product", "figma-users")
    end

    it "ends in every group above when the membership ends" do
      create(:group_membership, group: design, user:).destroy!

      expect(rows).to be_empty
    end

    it "drops a deleted group and its nestings, and brings none back on recover" do
      create(:group_membership, group: design, user:)
      product.destroy
      expect(rows.keys).to contain_exactly("design")
      expect(GroupNesting.count).to eq(0)

      Group.with_deleted.find(product.id).recover
      expect(rows.keys).to contain_exactly("design")
      expect(GroupClosure.where(ancestor_id: product.id).pluck(:descendant_id)).to eq([product.id])
    end

    it "keeps the rows of a user who is deleted out of the table" do
      create(:group_membership, group: design, user:)
      user.destroy!

      expect(EffectiveGroupMembership.where(user_id: user.id)).to be_empty
    end
  end

  describe "expiry" do
    let(:friday) { 3.days.from_now.change(usec: 0) }

    before { nest(design, product) }

    it "follows the latest of the ways into a group" do
      later = 5.days.from_now.change(usec: 0)
      own = create(:group_membership, group: product, user:, expires_at: friday)
      through = create(:group_membership, group: design, user:, expires_at: later)
      expect(rows["product"]).to eq([true, later])

      through.update!(expires_at: nil)
      expect(rows["product"]).to eq([true, nil])

      through.destroy!
      expect(rows["product"]).to eq([true, friday])
      own.destroy!
      expect(rows).to be_empty
    end

    it "ends at every level at once, before the sweep runs" do
      create(:group_membership, group: design, user:, expires_at: friday)

      travel_to(friday + 1.second) do
        expect(user.effective_groups.manual).to be_empty
        expect { ExpireGroupMembershipsJob.perform_now }.to have_enqueued_job(RevokeLostAppAccessJob).with(user_id: user.id).once
      end
      expect(rows).to be_empty
    end
  end

  describe "rules" do
    it "refuses a cycle and a chain that is too long, and changes nothing" do
      groups = chain(GroupGraph::MAX_LEVELS)

      expect { nest(groups.last, groups.first) }.to raise_error(described_class::Error, /inside itself/)
      expect { nest(groups.first, groups.first) }.to raise_error(described_class::Error, /inside itself/)
      expect { nest(groups.last, create(:group)) }.to raise_error(described_class::Error, /levels deep/)
      expect(GroupNesting.count).to eq(GroupGraph::MAX_LEVELS - 1)
    end

    it "measures the longest way, not the shortest" do
      groups = chain(GroupGraph::MAX_LEVELS)
      nest(groups.first, groups.last)

      expect { nest(create(:group), groups.first) }.to raise_error(described_class::Error, /levels deep/)
    end
  end

  describe "revocation" do
    before do
      nest(design, figma)
      create(:group_membership, group: design, user:)
    end

    it "compares only the start and the end of a move" do
      brand = create(:group, :team, name: "Brand")
      nest(brand, figma)

      expect do
        described_class.mutate! do
          GroupNesting.find_by!(child_group: design).destroy!
          nest(design, brand)
        end
      end.not_to have_enqueued_job(RevokeLostAppAccessJob)
      expect(rows.keys).to contain_exactly("design", "brand", "figma-users")
    end

    it "checks each person who lost a group, one time" do
      create(:group_membership, group: figma, user: create(:user, :verified))

      expect { GroupNesting.find_by!(child_group: design).destroy! }
        .to have_enqueued_job(RevokeLostAppAccessJob).with(user_id: user.id).exactly(:once)
    end

    it "checks a person whose direct membership ends while a nested one stays, because a waiver ends" do
      own = create(:group_membership, group: figma, user:)

      expect { own.destroy! }.to have_enqueued_job(RevokeLostAppAccessJob).with(user_id: user.id).once
      expect(rows["figma-users"]).to eq([false, nil])
    end

    it "sends nothing when the change is rolled back" do
      expect do
        ApplicationRecord.transaction(requires_new: true) do
          GroupNesting.find_by!(child_group: design).destroy!
          raise ActiveRecord::Rollback
        end
      end.not_to have_enqueued_job(RevokeLostAppAccessJob)
      expect(rows.keys).to contain_exactly("design", "figma-users")
    end
  end

  it "forgets the open change after an error, so the next write rebuilds" do
    expect { described_class.mutate! { raise "boom" } }.to raise_error("boom")

    create(:group_membership, group: design, user:)
    expect(rows.keys).to contain_exactly("design")
  end
end
