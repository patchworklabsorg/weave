# frozen_string_literal: true

require "rails_helper"

# Every admin route asks a policy before it does anything (see
# Admin::BaseController). A new controller with records in its routes needs a
# line in build_route_params.
RSpec.describe "Admin authorization", type: :request do
  let(:owner) { create(:user, :owner, :verified) }

  # The request parameters of a route, from real records: the loaders run
  # before the policy check.
  def route_params(controller) = (@route_params ||= {})[controller] ||= build_route_params(controller)

  def build_route_params(controller)
    case controller
    when "users", "staging_test_states", "user_program_grants", "user_thread_counts", "user_sensitive_data_accesses" then { id: member.p_id, user_id: member.p_id }
    when "user_impersonations" then { user_id: member.p_id, id: Impersonation.create!(admin: owner, user: member, started_at: Time.current).to_param }
    when "user_guardian_consents", "guardian_consents" then { user_id: member.p_id, id: consent.to_param }
    when "user_thread_count_entries" then { user_id: member.p_id, id: 0 }
    when "knots" then { id: knot.to_param }
    when "knot_change_requests" then { id: knot_request.to_param }
    when "deletion_requests" then { id: DeletionRequest.create!(user: member, source: "member").to_param }
    when "account_merges" then { id: create(:account_merge).to_param }
    when "groups" then { id: group.to_param }
    when "group_memberships" then { group_id: group.to_param, id: create(:group_membership, group:, user: member).to_param }
    when "group_nestings", "group_grants" then { group_id: group.to_param, id: 0 }
    when "patches", "patch_roles", "patch_role_assignments" then patch_params(controller)
    when "services", "service_keys", "service_webhooks" then service_params(controller)
    when /\Aoauth_application/ then application_params(controller)
    when "staging_mail_allowlist_entries" then { id: 0 }
    else { funder: "none" }
    end
  end

  def member = @member ||= create(:user, :verified)

  def group = @group ||= create(:group)

  def consent = @consent ||= create(:guardian_consent, user: member)

  def knot = @knot ||= create(:knot, :with_audit)

  def knot_request = KnotChanges.request_blacklist(knot, by: create(:user, :identity_team), blacklisted: true, reason: "Test").request

  def patch_params(controller)
    patch = create(:patch)
    return { id: patch.to_param } if controller == "patches"

    role = patch.roles.create!(key: "viewer", name: "Viewer", created_by: owner)
    return { patch_id: patch.to_param, id: role.to_param } if controller == "patch_roles"

    { patch_id: patch.to_param, role_id: role.to_param, id: role.assignments.create!(assignee: member, created_by: owner).to_param }
  end

  def service_params(controller)
    service = create(:service)
    case controller
    when "service_keys" then { service_id: service.to_param, id: create(:service_key, service:).to_param }
    when "service_webhooks" then { service_id: service.to_param, id: create(:service_webhook, service:).to_param }
    else { id: service.to_param }
    end
  end

  def application_params(controller)
    application = Doorkeeper::Application.create!(name: "App", redirect_uri: "https://app.example.com/cb")
    return { id: application.to_param } if controller == "oauth_applications"

    role = ApplicationRole.create!(application:, key: "viewer", name: "Viewer", created_by: owner)
    { oauth_application_id: application.to_param, role_id: role.to_param, id: role.to_param }
  end

  def admin_routes
    Rails.application.routes.routes.select { |route| route.defaults[:controller].to_s.start_with?("admin/") }
         .reject { |route| route.defaults[:action] == "stop_impersonating" }
  end

  # One pair for each verb a route answers, because a route can answer more
  # than one. OPTIONS is left out: a CORS preflight carries no cookies and has
  # to be answered before anything looks at the person, so it asks no policy.
  # See CommandBarEndpoint.
  def admin_route_verbs
    admin_routes.flat_map { |route| route.verb.split("|").map { |verb| [route, verb] } }
                .reject { |_route, verb| verb == "OPTIONS" }
  end

  # Whether the request stops at the policy check. Every check raises
  # `stopped` here, so a route that answers never asked, or acted first. A
  # policy without the route's query raises NameError.
  def asks_first?(route, verb, stopped)
    values = route_params(route.defaults[:controller].delete_prefix("admin/"))
    path = route.path.required_names.reduce(route.path.spec.to_s.delete_suffix("(.:format)")) do |spec, name|
      spec.sub(":#{name}", values.fetch(name.to_sym).to_s)
    end
    process(verb.downcase.to_sym, path)
    false
  rescue stopped
    true
  end

  it "asks a policy on every route, before the action runs" do
    sign_in_via_magic_link(owner)
    stopped = Class.new(StandardError)
    allow(Pundit::Context).to receive(:new).and_wrap_original do |original, **options|
      original.call(**options).tap do |context|
        allow(context).to receive(:authorize) do |record, query:, policy_class:|
          (policy_class || Pundit::PolicyFinder.new(record).policy!).instance_method(query)
          raise stopped
        end
      end
    end

    expect(admin_routes.size).to be > 100
    silent = admin_route_verbs.reject { |route, verb| asks_first?(route, verb, stopped) }
    expect(silent.map { |route, verb| "#{verb} #{route.path.spec}" }).to be_empty
  end

  it "keeps the mounted engine pages open to an admin" do
    sign_in_via_magic_link(create(:user, :superadmin, :verified))

    get "/admin/console"

    expect(response).to have_http_status(:ok)
    # Its pages don't render with the test queue adapter.
    expect(MissionControl::Jobs::ApplicationController).to be < Admin::EngineController
  end

  # Each of these had a button for one tier and a check for another.
  describe "where the page and the check disagreed" do
    let(:application) { Doorkeeper::Application.create!(name: "App", redirect_uri: "https://app.example.com/cb") }

    it "hides Impersonate from an admin, who may not impersonate" do
      member
      sign_in_via_magic_link(create(:user, :admin, :verified))

      get admin_user_path(member)
      expect(response.body).not_to include(impersonate_admin_user_path(member))

      get admin_users_path
      expect(response.body).not_to include(impersonate_admin_user_path(member))

      expect { post impersonate_admin_user_path(member) }.to change { Impersonation.where(denied: true).count }.by(1)
      expect(response).to redirect_to(admin_users_path)
      expect(session[:admin_id]).to be_nil
    end

    it "shows Impersonate to a superadmin" do
      sign_in_via_magic_link(create(:user, :superadmin, :verified))

      get admin_user_path(member)

      expect(response.body).to include(impersonate_admin_user_path(member))
    end

    it "lets only an owner delete an app" do
      application
      sign_in_via_magic_link(create(:user, :superadmin, :verified))

      expect { delete admin_oauth_application_path(application) }.not_to change(Doorkeeper::Application, :count)
      expect(flash[:alert]).to eq("Only an owner can delete an app.")

      delete logout_path
      sign_in_via_magic_link(owner)
      expect { delete admin_oauth_application_path(application) }.to change(Doorkeeper::Application, :count).by(-1)
    end

    it "lets only an owner replace a Weave ID" do
      sign_in_via_magic_link(create(:user, :superadmin, :verified))

      expect { patch regen_pid_admin_user_path(member) }.not_to(change { member.reload.p_id })
      expect(flash[:alert]).to include("Only an owner")
    end

    it "shows Edit to an admin, who may edit an app" do
      sign_in_via_magic_link(create(:user, :admin, :verified))

      get admin_oauth_application_path(application)

      expect(response.body).to include(edit_admin_oauth_application_path(application))
      expect(response.body).not_to include("Restrict access")
    end
  end
end
