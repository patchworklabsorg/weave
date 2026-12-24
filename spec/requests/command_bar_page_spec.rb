# frozen_string_literal: true

require "rails_helper"

# What the signed-in page gives the shared command bar (needle): the registry it
# may ask, and who its recent picks belong to.
RSpec.describe "Command bar in the page", type: :request do
  let(:page) { Nokogiri::HTML(response.body) }

  def bar = page.at_css("pw-command-bar")
  def registry = JSON.parse(page.at_css("[data-command-bar-registry]").text)

  it "names the person the recent picks belong to, and not the person" do
    user = create(:user, :verified)
    sign_in_via_magic_link(user)

    get profile_sessions_path

    expect(bar["person"]).to eq(CommandBar.person_key(user.p_id))
    expect(bar["person"]).to be_present
    expect(response.body).not_to include(user.p_id)
  end

  # Without it the bar keeps no recent picks and warns in the console; with the
  # wrong one it would keep the last person's.
  it "gives every signed-in page the same value for one person" do
    user = create(:user, :verified)
    sign_in_via_magic_link(user)

    get profile_sessions_path
    first = bar["person"]
    get root_path

    expect(bar["person"]).to eq(first)
  end

  # The bar asks this app through local-search and calls an entry a peer when
  # its origin is not window.location.origin. With a "search" in its own entry
  # Weave is a peer of Weave at any origin that is not the registry's, which is
  # a fetch connect-src does not allow and a second Weave section that says it
  # did not answer.
  it "does not offer Weave to itself as a peer" do
    sign_in_via_magic_link(create(:user, :verified))

    get profile_sessions_path

    own = registry["apps"].find { |app| app["key"] == CommandBar::KEY }
    expect(own).not_to have_key("search")
    expect(registry["apps"].reject { |app| app["key"] == CommandBar::KEY }).to all(have_key("search"))
  end

  it "has no bar at all when nobody is signed in" do
    get login_path

    expect(bar).to be_nil
    expect(response.body).not_to include("data-command-bar-registry")
  end

  # The page carries `person`, so a copy of it that comes back later carries the
  # person it was rendered for. The next person at that browser loses their
  # recent picks to it, and a pick they make on it is stored under the first
  # person. Two caches can hand that page back: the browser's own, and Turbo's
  # snapshot, which no response header reaches.
  describe "caching" do
    it "keeps a signed-in page out of the browser's cache" do
      sign_in_via_magic_link(create(:user, :verified))

      get profile_sessions_path

      expect(response.headers["Cache-Control"]).to eq("no-store")
    end

    it "tells Turbo not to show the page again either" do
      sign_in_via_magic_link(create(:user, :verified))

      get profile_sessions_path

      expect(response.body).to include('name="turbo-cache-control" content="no-cache"')
    end

    it "leaves a signed-out page alone" do
      get login_path

      expect(response.headers["Cache-Control"]).not_to eq("no-store")
      expect(response.body).not_to include("turbo-cache-control")
    end
  end
end
