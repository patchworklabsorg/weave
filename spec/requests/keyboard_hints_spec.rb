# frozen_string_literal: true

require "rails_helper"

# The keyboard shortcuts of the admin layout: the hints strip, the rows that
# j and k move through, and the page that b goes back to (see KeyboardHints).
# The keys themselves run in keynav_controller.js.
RSpec.describe "Keyboard hints", type: :request do
  let(:admin) { create(:user, :admin, :verified) }
  let(:member) { create(:user, :verified) }

  def page = Capybara.string(response.body)

  def strip = page.find("section.key-hints", visible: :all)

  def strip_open? = strip["hidden"].nil?

  def names = page.all("section.key-hints input[name='names[]']", visible: :all).map(&:value)

  def back = page.find("[data-controller=keynav]")["data-keynav-back-value"]

  context "when signed in as an admin" do
    before do
      member
      sign_in_via_magic_link(admin)
    end

    it "shows the hints of a list until the admin has seen them" do
      get admin_users_path
      expect(names).to eq(%w[list back command_bar])
      expect(strip_open?).to be(true)

      expect { patch keyboard_hints_path, params: { names: } }.not_to(change { [admin.versions.count, admin.reload.updated_at] })
      expect(response).to have_http_status(:no_content)

      get admin_users_path
      expect(strip_open?).to be(false)
    end

    it "opens again on a page with a hint the admin has not seen" do
      patch keyboard_hints_path, params: { names: %w[back command_bar] }

      get admin_user_path(member)
      expect(names).to eq(%w[back command_bar])
      expect(strip_open?).to be(false)

      get admin_users_path
      expect(strip_open?).to be(true)
    end

    it "stores known names only, once" do
      patch keyboard_hints_path, params: { names: %w[back nonsense] }
      patch keyboard_hints_path, params: { names: %w[back list] }

      expect(admin.reload.seen_keyboard_hints).to eq(%w[back list])
    end

    it "goes back from a record to its list, from the list to the dashboard, and no further" do
      service = create(:service)
      key = create(:service_key, service:)

      get admin_service_key_path(service, key)
      expect(back).to eq(admin_service_path(service))
      get admin_service_path(service)
      expect(back).to eq(admin_services_path)
      get admin_services_path
      expect(back).to eq(admin_root_path)
      get admin_root_path
      expect(back).to be_blank
      expect(names).to eq(%w[list command_bar])
    end

    it "goes back from an edit page to its record" do
      get edit_admin_user_path(member)

      expect(back).to eq(admin_user_path(member))
    end

    it "has no back key on a page that a form submit rendered" do
      post admin_users_path, params: { user: { first_name: "Half", email: "not-an-email" } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(back).to be_blank
      expect(names).to eq(%w[command_bar])
    end

    it "marks one link per row, and only rows the admin can open" do
      create(:user, :owner)
      create_list(:group, 2)

      get admin_users_path
      expect(page.all("tr [data-row-link]").pluck("href")).to contain_exactly(admin_user_path(admin), admin_user_path(member))
      get admin_groups_path
      expect(page.all("tbody tr").map { |row| row.all("[data-row-link]").size }).to all(eq(1))
    end
  end

  it "works in the identity area, without the admin-only hint" do
    verifier = create(:user, :identity_team, :verified, role: "user")
    verification = create(:verification)
    sign_in_via_magic_link(verifier)

    get identity_verifications_path
    expect(names).to eq(%w[list])
    expect(page).to have_css(".record [data-row-link][href='#{identity_verification_path(verification)}']")

    patch keyboard_hints_path, params: { names: }
    expect(verifier.reload.seen_keyboard_hints).to eq(%w[list])
  end

  it "has no back key where a value or an image is shown once" do
    superadmin = create(:user, :superadmin, :verified, identity_team: true)
    sign_in_via_magic_link(superadmin)

    post admin_service_keys_path(create(:service)), params: { service_key: { name: "New" } }
    expect(response.body).to include("Copy it now")
    expect(back).to be_blank

    [identity_break_glass_records_path, new_identity_key_ceremony_path, identity_key_custody_path].each do |path|
      get path
      expect(response).to have_http_status(:ok), path
      expect(back).to be_blank, path
    end
  end

  it "saves nothing on the account that an admin impersonates" do
    superadmin = create(:user, :superadmin, :verified)
    sign_in_via_magic_link(superadmin)
    post impersonate_admin_user_path(member)

    patch keyboard_hints_path, params: { names: %w[back] }

    expect(response).to have_http_status(:no_content)
    expect([member, superadmin].map { |user| user.reload.seen_keyboard_hints }).to eq([[], []])
  end

  it "needs a sign-in" do
    patch keyboard_hints_path, params: { names: %w[back] }

    expect(response).to redirect_to("/login")
  end

  # A controller that declares the list hint promises rows to move through. The
  # rows can be in a partial that the index renders from its own folder.
  it "declares the list hint exactly where an index marks its rows" do
    Rails.application.eager_load!
    declared = [Admin::BaseController, Identity::BaseController].flat_map(&:descendants)
                                                                .select { |controller| controller.keyboard_hint_rules.assoc(:list) }.map(&:controller_path)
    marks_rows = lambda do |path|
      partials = path.read.scan(/render "(\w+)"/).flatten.map { |name| path.dirname.join("_#{name}.html.erb") }
      [path, *partials].any? { |file| file.read.include?("row_link: true") }
    end
    marked = Rails.root.glob("app/views/{admin,identity}/**/index.html.erb").select(&marks_rows)
                  .map { |path| path.dirname.relative_path_from(Rails.root.join("app/views")).to_s }

    expect(declared).to match_array(marked)
  end
end
