# frozen_string_literal: true

require "rails_helper"

# The ⌘K command bar asks this endpoint for users, groups and OAuth apps.
# It is admin-only, JSON-only, and returns a flat list of
# { type, label, hint, path }.
RSpec.describe "Admin search", type: :request do
  let(:admin) { create(:user, :admin, :verified) }
  let!(:member) { create(:user, :verified, first_name: "Ada", last_name: "Lovelace", email: "ada@example.com") }
  let!(:group) { create(:group, name: "Analytical Engines", slug: "engines") }
  let!(:application) do
    Doorkeeper::Application.create!(name: "Adagio", redirect_uri: "https://adagio.example.com/cb", scopes: "profile")
  end

  def results
    JSON.parse(response.body)
  end

  context "when signed in as an admin" do
    before { sign_in_via_magic_link(admin) }

    it "finds users, groups and apps by a partial match" do
      get admin_search_path(q: "ada", format: :json)

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/json")

      user_hit = results.find { |r| r["type"] == "user" && r["label"] == "Ada Lovelace" }
      expect(user_hit).to include("hint" => "ada@example.com · #{member.p_id}", "path" => admin_user_path(member))


      app_hit = results.find { |r| r["type"] == "application" }
      expect(app_hit).to include("label" => "Adagio", "hint" => application.uid, "path" => admin_oauth_application_path(application))

      expect(results.map { |r| r["type"] }).not_to include("group")
    end

    it "finds groups by name or slug" do
      get admin_search_path(q: "engines", format: :json)

      expect(results).to include(a_hash_including("type" => "group", "label" => "Analytical Engines", "path" => admin_group_path(group)))
    end

    it "finds a user by PWL id" do
      get admin_search_path(q: member.p_id, format: :json)

      expect(results).to include(a_hash_including("type" => "user", "label" => "Ada Lovelace"))
    end

    it "gives a pasted public id its own result, and only that one" do
      get admin_search_path(q: member.public_id, format: :json)
      expect(results).to eq([{ "type" => "user", "label" => "Ada Lovelace", "hint" => "ada@example.com · #{member.p_id}",
                               "path" => admin_user_path(member)
}])

      get admin_search_path(q: group.public_id, format: :json)
      expect(results).to contain_exactly(a_hash_including("type" => "group", "path" => admin_group_path(group)))

      get admin_search_path(q: application.public_id, format: :json)
      expect(results).to contain_exactly(a_hash_including("type" => "application", "path" => admin_oauth_application_path(application)))
    end

    it "opens the page of every kind of record it finds" do
      service = create(:service)
      webhook = create(:service_webhook, service:)
      impersonation = Impersonation.create!(admin: create(:user, :owner), user: member, started_at: Time.current)
      records = [service, create(:service_key, service:), webhook, create(:patch), impersonation, create(:thread_count_entry, user: member)]

      records.each do |record|
        get admin_search_path(q: record.public_id, format: :json)
        expect(results).to contain_exactly(a_hash_including("type" => "record", "hint" => record.public_id)), record.public_id

        get results.first["path"]
        expect(response).to have_http_status(:ok), record.public_id
      end
    end

    it "finds users past the ones this admin may not open" do
      16.times { |n| create(:user, :superadmin, first_name: "Aaa#{n}", last_name: "Shared") }
      create(:user, :verified, first_name: "Zoe", last_name: "Shared")

      get admin_search_path(q: "shared", format: :json)

      expect(results.pluck("label")).to eq(["Zoe Shared"])
    end

    it "gives identity records to the identity team only" do
      ids = [create(:verification, user: member), create(:knot), create(:deletion_request)].map(&:public_id)

      ids.each do |id|
        get admin_search_path(q: id, format: :json)
        expect(results).to eq([]), id
      end

      delete logout_path
      sign_in_via_magic_link(create(:user, :identity_team, :verified))
      ids.each do |id|
        get admin_search_path(q: id, format: :json)
        expect(results.pluck("hint")).to eq([id])
        get results.first["path"]
        expect(response).to have_http_status(:ok), id
      end
    end

    it "returns nothing for a query under two characters" do
      get admin_search_path(q: "a", format: :json)

      expect(results).to eq([])
    end

    it "treats SQL wildcards as plain text" do
      get admin_search_path(q: "%", format: :json)

      expect(results).to eq([])
    end

    it "caps each type at five results" do
      6.times { |n| create(:user, :verified, first_name: "Zed#{n}", last_name: "Searchable") }

      get admin_search_path(q: "searchable", format: :json)

      expect(results.count { |r| r["type"] == "user" }).to eq(5)
    end
  end

  # The refusals below changed shape when the shared command bar (needle)
  # started reading this endpoint from the other Patchwork apps. They used to
  # be 302s to the login page. Cross-origin a redirect is opaque: the bar
  # cannot read where it went, so it could not tell "sign in" from "you may
  # not" and reported that Weave was down. See CommandBarEndpoint.
  describe "refusals" do
    it "gives a member an empty list, not an error and not a redirect" do
      sign_in_via_magic_link(member)

      get admin_search_path(q: "ada", format: :json)

      # Deliberately the same answer as "nothing matched". Saying "you may not
      # search Weave" is itself a fact about this person's standing, and the
      # bar would ask for it on every keystroke.
      expect(response).to have_http_status(:ok)
      expect(results).to eq([])
      expect(response.body).not_to include("Ada Lovelace")
    end

    it "gives 401 signed out, so the bar can offer to sign in" do
      get admin_search_path(q: "ada", format: :json)

      expect(response).to have_http_status(:unauthorized)
      expect(response.body).not_to include("Ada Lovelace")
    end

    # The route used to sit inside `constraints AdminConstraint.new`, which
    # refused three kinds of caller: no valid session, not an admin, and an
    # admin who signed in with one factor while two are required. The route is
    # outside that block now, so the controller chain has to refuse all three
    # itself. One example each, below and above.
    it "refuses an admin who still owes a second factor" do
      sign_in_via_magic_link(admin, two_factor: false)

      get admin_search_path(q: "ada", format: :json)

      expect(response).not_to have_http_status(:ok)
      expect(response).not_to have_http_status(:redirect)
      expect(response.body).not_to include("Ada Lovelace")
    end

    it "refuses an admin whose account was suspended after they signed in" do
      sign_in_via_magic_link(admin)
      admin.suspend!

      get admin_search_path(q: "ada", format: :json)

      expect(response).to have_http_status(:unauthorized)
      expect(response.body).not_to include("Ada Lovelace")
    end

    # `defaults: { format: :json }` is the default, not a constraint:
    # `/admin/search.html` resolves as HTML, and authentication answers HTML
    # with a redirect to the sign-in page. Cross-origin a redirect is opaque, so
    # rule 1 has to hold for every format the route can be asked for.
    it "answers json even when html is asked for" do
      get "/admin/search.html", params: { q: "ada" }

      expect(response).to have_http_status(:unauthorized)
      expect(response.media_type).to eq("application/json")
    end

    it "never redirects, whoever is asking" do
      [-> {}, -> { sign_in_via_magic_link(member) }].each do |sign_in|
        sign_in.call
        get admin_search_path(q: "ada", format: :json)
        expect(response).not_to have_http_status(:redirect)
      end
    end
  end

  describe "cross-origin access" do
    let(:peer) { CommandBar.peer_origins.first }

    before { sign_in_via_magic_link(admin) }

    it "lets a registered Patchwork app read the results" do
      get admin_search_path(q: "ada", format: :json), headers: { "Origin" => peer }

      expect(response.headers["Access-Control-Allow-Origin"]).to eq(peer)
      expect(response.headers["Access-Control-Allow-Credentials"]).to eq("true")
      expect(response.headers["Vary"].to_s).to include("Origin")
    end

    it "does not answer an origin outside the registry" do
      get admin_search_path(q: "ada", format: :json), headers: { "Origin" => "https://evil.example" }

      expect(response.headers["Access-Control-Allow-Origin"]).to be_nil
    end

    it "does not fall for an origin that only ends with ours" do
      get admin_search_path(q: "ada", format: :json),
          headers: { "Origin" => "https://weave.patchworklabs.org.evil.example" }

      expect(response.headers["Access-Control-Allow-Origin"]).to be_nil
    end

    it "keeps the headers on a refusal, or the 401 reads as a dead app" do
      reset!
      get admin_search_path(q: "ada", format: :json), headers: { "Origin" => peer }

      expect(response).to have_http_status(:unauthorized)
      expect(response.headers["Access-Control-Allow-Origin"]).to eq(peer)
    end

    # The bar sends no preflight for this request as written. The day it adds a
    # header that makes the browser ask first, a route that answers GET alone
    # sends the preflight to `admin/*path`, which redirects with no CORS
    # headers, and the bar reads that as "Weave did not answer".
    it "answers a preflight from a registered app" do
      process(:options, admin_search_path, headers: { "Origin" => peer })

      expect(response).to have_http_status(:no_content)
      expect(response.headers["Access-Control-Allow-Origin"]).to eq(peer)
      expect(response.headers["Access-Control-Allow-Credentials"]).to eq("true")
      expect(response.headers["Access-Control-Allow-Methods"]).to include("GET")
    end

    it "does not answer a preflight from anywhere else" do
      process(:options, admin_search_path, headers: { "Origin" => "https://evil.example" })

      expect(response.headers["Access-Control-Allow-Origin"]).to be_nil
    end
  end

  # The rows name people: a full name, an email address and a Weave ID. Rails
  # answers `private`, which keeps them out of a shared cache but still lets the
  # browser write them to its own disk, where they outlive the sign-out.
  describe "caching" do
    let(:peer) { CommandBar.peer_origins.first }

    it "keeps the answer out of every cache" do
      sign_in_via_magic_link(admin)

      get admin_search_path(q: "ada", format: :json), headers: { "Origin" => peer }

      expect(response.headers["Cache-Control"]).to eq("no-store")
    end

    it "keeps a refusal out of every cache too" do
      get admin_search_path(q: "ada", format: :json), headers: { "Origin" => peer }

      expect(response).to have_http_status(:unauthorized)
      expect(response.headers["Cache-Control"]).to eq("no-store")
    end
  end
end
