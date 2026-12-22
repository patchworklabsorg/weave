# frozen_string_literal: true

require "rails_helper"

# The effective memberships decide who may use an app. Group::Membership,
# GroupNesting and Group keep them in line through callbacks (see GroupGraph).
# A write that skips callbacks leaves someone with access they lost, so no
# code outside GroupGraph may use one on these tables.
RSpec.describe "Writes to the group tables" do # rubocop:disable RSpec/DescribeClass
  skipping = /\.(?:delete_all|delete|delete_by|update_all|update_columns?|insert_all!?|insert!?|upsert_all|upsert|import)\b/
  tables = /Group::Membership|group_memberships|GroupNesting|group_nestings|(?:child|parent)_nestings|GroupClosure|group_closures|EffectiveGroupMembership|effective_group_memberships|group\w*\.memberships|\bmemberships?\b|\bGroup\b(?!::)|\bgroups?\b/
  sql = /(?:DELETE FROM|UPDATE|INSERT INTO)\s+"?(?:group_memberships|group_nestings|group_closures|effective_group_memberships)/i

  it "never skip the callbacks" do
    files = Rails.root.glob("{app,lib}/**/*.{rb,rake}") - [Rails.root.join("app/services/group_graph.rb")]
    offenses = files.flat_map do |file|
      file.each_line.with_index(1).filter_map do |line, number|
        code = line.sub(/^\s*#.*/, "")
        "#{file.relative_path_from(Rails.root)}:#{number}" if (code.match?(skipping) && code.match?(tables)) || code.match?(sql)
      end
    end

    expect(offenses).to be_empty
  end
end
