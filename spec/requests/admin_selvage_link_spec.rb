# frozen_string_literal: true

require "rails_helper"

# "Open in Selvage" on a user: the admin user page and the command bar search.
# Only a member of a Selvage group sees it, and only for a user with a Slack
# account.
RSpec.describe "Admin Selvage link", type: :request do
  let(:admin) { create(:user, :admin, :verified) }
  let(:member) { create(:user, :verified, first_name: "Ada", last_name: "Lovelace", slack_id: "U0ADA") }
  # From the registry, which is also the list of origins the bar lets a row link
  # to. A hardcoded host here would pass while the row is dropped in the browser.
  let(:selvage_url) { "#{CommandBar.origin_for('selvage')}/admin/members/weave/#{member.p_id}" }

  def page_link
    get admin_user_path(member)
    expect(response).to have_http_status(:ok)
    response.parsed_body.at_css("a:contains('Open in Selvage')")
  end

  def search_hits
    get admin_search_path(q: member.p_id, format: :json)
    expect(response.parsed_body.pluck("type")).to include("user")
    response.parsed_body.select { |result| result["type"] == "selvage" }
  end

  def add_to_group(slug, **attributes)
    create(:group_membership, group: create(:group, name: slug, slug:), user: admin, **attributes)
  end

  before { sign_in_via_magic_link(admin) }

  %w[selvage-moderators selvage-admins].each do |slug|
    it "shows the link to a member of #{slug}" do
      add_to_group(slug)

      expect(page_link["href"]).to eq(selvage_url)
      expect(search_hits).to eq([{ "type" => "selvage", "label" => "Open Ada Lovelace in Selvage",
                                   "hint" => member.p_id, "path" => selvage_url
}])
    end
  end

  it "gives the action for a pasted public id too" do
    add_to_group("selvage-moderators")

    get admin_search_path(q: member.public_id, format: :json)
    expect(response.parsed_body.pluck("type")).to eq(%w[user selvage])
  end

  it "hides the link from an admin in no Selvage group" do
    add_to_group("engines")

    expect(page_link).to be_nil
    expect(search_hits).to be_empty
  end

  it "hides the link after the group membership expires" do
    add_to_group("selvage-moderators", expires_at: 1.day.from_now)

    travel_to(2.days.from_now) do
      sign_in_via_magic_link(admin)
      expect(page_link).to be_nil
      expect(search_hits).to be_empty
    end
  end

  it "hides the link for a user with no Slack account" do
    add_to_group("selvage-moderators")
    member.update!(slack_id: nil)

    expect(page_link).to be_nil
    expect(search_hits).to be_empty
  end

  it "links to Selvage staging from Weave staging" do
    expect(SelvageLink.url_for(member, env: { "WEAVE_ENV" => "staging" }))
      .to eq("https://selvage-staging.patchworklabs.org/admin/members/weave/#{member.p_id}")
  end

  # The bar keeps a row only when its origin is in the registry for this
  # environment (needle, #safeUrl). An origin from anywhere else is dropped
  # without a message, which is the hardest kind of mistake to notice.
  it "links to an origin the bar is allowed to open" do
    %w[production staging development].each do |environment|
      origin = CommandBar.origin_for("selvage", environment)

      expect(CommandBar.origins(environment)).to include(origin), environment
    end
  end
end
