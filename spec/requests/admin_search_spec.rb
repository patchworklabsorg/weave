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

  it "is not available to members" do
    sign_in_via_magic_link(member)

    get admin_search_path(q: "ada", format: :json)

    expect(response).not_to have_http_status(:ok)
    expect(response.body).not_to include("Ada Lovelace")
  end

  it "is not available signed out" do
    get admin_search_path(q: "ada", format: :json)

    expect(response).not_to have_http_status(:ok)
  end
end
