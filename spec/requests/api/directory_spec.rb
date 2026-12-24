# frozen_string_literal: true

require "rails_helper"

# Apps check users again without a browser session. The directory shows only
# what the app could see in claims at sign-in.
RSpec.describe "Directory API", type: :request do
  let(:application) do
    Doorkeeper::Application.create!(name: "Krater", redirect_uri: "https://krater.example.com/cb",
                                    scopes: "openid profile groups roles directory", access_policy: "restricted")
  end
  let(:reviewer) { create(:user, :verified, :accepted_code_of_conduct, slack_id: "U0REVIEW") }
  let(:reviewers) { create(:group, name: "Krater Reviewers") }
  let(:role) { ApplicationRole.create!(application: application, key: "reviewer", name: "Reviewer") }

  def app_token(app = application, scopes: "directory")
    Doorkeeper::AccessToken.create!(application: app, scopes: scopes).plaintext_token
  end

  def directory_get(path, token: app_token, params: {})
    get path, params: params, headers: { "Authorization" => "Bearer #{token}" }
    response.parsed_body
  end

  before do
    create(:group_membership, group: reviewers, user: reviewer)
    ApplicationRoleAssignment.create!(role: role, assignee: reviewers)
  end

  describe "GET /api/v1/directory/users/:sub" do
    it "returns the user with this app's groups and roles" do
      body = directory_get(api_v1_directory_user_path(reviewer.p_id))

      expect(response).to have_http_status(:ok)
      expect(body).to eq(
        "sub" => reviewer.p_id, "name" => reviewer.full_name, "email" => reviewer.email,
        "email_verified" => true, "slack_id" => "U0REVIEW", "slack_member" => reviewer.slack_member?,
        "slack_required" => true, "code_of_conduct_required" => true,
        "groups" => ["krater-reviewers"], "roles" => ["reviewer"], "active" => true, "minor" => false, "guardian_verified" => false,
        "verification_status" => "needs_submission", "us_resident" => nil, "us_residency_checked_on" => nil,
        "demographics_answered" => false
      )
    end

    it "gives the patch roles only to an app allowed the patches scope" do
      ganymede = create(:patch, slug: "ganymede", name: "Project Ganymede")
      PatchRoleAssignment.create!(role: ganymede.roles.create!(key: "viewer", name: "Viewer"), assignee: reviewer)

      expect(directory_get(api_v1_directory_user_path(reviewer.p_id))).not_to have_key("patches")

      application.update!(scopes: "openid profile groups roles directory patches")
      expect(directory_get(api_v1_directory_user_path(reviewer.p_id))).to include("patches" => { "ganymede" => ["viewer"] })
    end

    context "when the directory_field_scopes flag is on" do
      before { Flipper.enable(:directory_field_scopes) }

      it "gives an app with only the directory scope the ID and whether the user can sign in" do
        application.update!(scopes: "directory")

        expect(directory_get(api_v1_directory_user_path(reviewer.p_id))).to eq("sub" => reviewer.p_id, "active" => true)
      end

      {
        "profile"      => %w[name],
        "email"        => %w[email email_verified],
        "basic_info"   => %w[name email email_verified],
        "slack"        => %w[slack_id slack_member slack_required code_of_conduct_required],
        "groups"       => %w[groups],
        "roles"        => %w[roles],
        "verification" => %w[verification_status],
        "residency"    => %w[us_resident us_residency_checked_on],
        "age"          => %w[age_band minor],
        "patches"      => %w[patches],
        "guardian"     => %w[guardian_verified],
        "demographics" => %w[demographics_answered],
        "slack_lookup" => %w[slack_id],
        "phone"        => []
      }.each do |scope, fields|
        it "adds #{fields.any? ? fields.to_sentence : 'nothing'} for the #{scope} scope" do
          application.update!(scopes: "directory #{scope}")

          expect(directory_get(api_v1_directory_user_path(reviewer.p_id)).keys).to match_array(%w[sub active] + fields)
        end
      end

      it "limits the lists too" do
        application.update!(scopes: "directory roles")

        body = directory_get(api_v1_directory_users_path, params: { role: "reviewer" })

        expect(body["users"]).to eq([{ "sub" => reviewer.p_id, "roles" => ["reviewer"], "active" => true }])
      end

      it "reads the app's scopes, so a token with only the directory scope gets every allowed field" do
        application.update!(scopes: "directory email")

        body = directory_get(api_v1_directory_user_path(reviewer.p_id), token: app_token(scopes: "directory"))

        expect(body).to include("email" => reviewer.email)
      end
    end

    context "with a user the app may not serve" do
      let(:outsider) { create(:user, :verified, slack_id: "U0OUTSIDE") }

      it "answers 404 without the slack_lookup scope" do
        body = directory_get(api_v1_directory_user_path(outsider.p_id))

        expect(response).to have_http_status(:not_found)
        expect(body).to eq("error" => "not_found")
      end

      context "when the app is allowed the slack_lookup scope" do
        before { application.update!(scopes: "openid profile groups roles directory slack_lookup") }

        it "gives only the sub and the Slack ID" do
          body = directory_get(api_v1_directory_user_path(outsider.p_id))

          expect(response).to have_http_status(:ok)
          expect(body).to eq("sub" => outsider.p_id, "slack_id" => "U0OUTSIDE")
        end

        it "also answers for a user under the minimum age" do
          application.update!(access_policy: "everyone")
          outsider.update_columns(birthday: 12.years.ago.to_date) # rubocop:disable Rails/SkipsModelValidations

          expect(directory_get(api_v1_directory_user_path(outsider.p_id))).to eq("sub" => outsider.p_id, "slack_id" => "U0OUTSIDE")
        end

        it "answers 404 for a user with no Slack ID and for an unknown user" do
          outsider.update!(slack_id: nil)

          [outsider.p_id, "PWL000000000"].each do |sub|
            directory_get(api_v1_directory_user_path(sub))
            expect(response).to have_http_status(:not_found)
          end
        end

        it "still gives every field for a user the app may serve" do
          expect(directory_get(api_v1_directory_user_path(reviewer.p_id))).to include("active" => true, "email" => reviewer.email)
        end

        it "still leaves the user out of the lists" do
          create(:group_membership, group: reviewers, user: outsider)
          outsider.update_columns(birthday: 12.years.ago.to_date) # rubocop:disable Rails/SkipsModelValidations

          body = directory_get(api_v1_directory_users_path, params: { group: reviewers.slug })
          expect(body["users"].pluck("sub")).to eq([reviewer.p_id])
        end

        it "still needs the directory scope" do
          application.update!(scopes: "openid profile slack_lookup")

          directory_get(api_v1_directory_user_path(outsider.p_id))
          expect(response).to have_http_status(:forbidden)
        end
      end
    end

    it "says when a sponsored project's group waives Slack and the code of conduct" do
      sponsored = create(:group, waives_code_of_conduct: true, waives_slack: true)
      create(:group_membership, group: sponsored, user: reviewer)

      body = directory_get(api_v1_directory_user_path(reviewer.p_id))

      expect(body).to include("slack_required" => false, "code_of_conduct_required" => false)
    end

    it "says when an admin exempted the user from the code of conduct, while Slack is still required" do
      reviewer.update!(code_of_conduct_exempt: true)

      body = directory_get(api_v1_directory_user_path(reviewer.p_id))

      expect(body).to include("slack_required" => true, "code_of_conduct_required" => false)
    end

    it "says when the user answered the demographics form, and never the answers" do
      DemographicsVault.record(reviewer, { "gender_identity" => "woman" })

      body = directory_get(api_v1_directory_user_path(reviewer.p_id))

      expect(body).to include("demographics_answered" => true)
      expect(body.to_json).not_to include("woman", "gender")
    end

    it "gives the identity verification status, and no value from the ID" do
      create(:verification, :verified, user: reviewer)

      body = directory_get(api_v1_directory_user_path(reviewer.p_id))

      expect(body).to include("verification_status" => "verified")
      expect(body.keys).not_to include("document_type", "document_number", "date_of_birth")
    end

    it "returns the US residency result, but not the state" do
      create(:verification, :verified, user: reviewer)
      ResidencyCheck.create!(user: reviewer, source: "identity_call", evidence_type: "id_document", status: "decided",
                             us_resident: true, us_state: "NY", decided_at: Time.zone.local(2026, 10, 1))

      body = directory_get(api_v1_directory_user_path(reviewer.p_id))

      expect(body).to include("us_resident" => true, "us_residency_checked_on" => "2026-10-01")
      expect(body.to_json).not_to include("NY")
    end

    it "leaves out the age band when the app is not allowed the age scope" do
      body = directory_get(api_v1_directory_user_path(reviewer.p_id))

      expect(body).not_to include("age_band", "birthday", "slack_birthday", "acknowledged_over_13_at")
    end

    it "returns the age band, never the birthday, when the app is allowed the age scope" do
      application.update!(scopes: "openid profile groups roles directory age")
      reviewer.update!(birthday: 15.years.ago.to_date, slack_birthday: 15.years.ago.to_date)
      create(:guardian_consent, :granted, user: reviewer)

      body = directory_get(api_v1_directory_user_path(reviewer.p_id))

      expect(body).to include("age_band" => "13_17")
      expect(body).not_to include("birthday", "slack_birthday", "acknowledged_over_13_at")
      expect(body.to_json).not_to include(reviewer.birthday.iso8601)
    end

    it "leaves out the age band when the birthday is not known" do
      application.update!(scopes: "openid profile groups roles directory age")
      reviewer.update!(birthday: nil)

      expect(directory_get(api_v1_directory_user_path(reviewer.p_id))).not_to have_key("age_band")
    end

    it "says when a Weave admin verified the guardian" do
      reviewer.update!(birthday: 15.years.ago.to_date)
      create(:guardian_consent, :granted, user: reviewer, verified_at: 1.day.ago)

      expect(directory_get(api_v1_directory_user_path(reviewer.p_id))).to include("minor" => true, "guardian_verified" => true)
    end

    it "says when the user is under 18" do
      reviewer.update!(birthday: 15.years.ago.to_date)
      # Without consent the app may not serve them, so the directory hides them.
      create(:guardian_consent, :granted, user: reviewer)

      expect(directory_get(api_v1_directory_user_path(reviewer.p_id))).to include("minor" => true)
    end

    it "hides groups and roles that are not linked to the app" do
      other = Doorkeeper::Application.create!(name: "Other", redirect_uri: "https://other.example.com/cb")
      other_role = ApplicationRole.create!(application: other, key: "owner", name: "Owner")
      ApplicationRoleAssignment.create!(role: other_role, assignee: reviewer)
      create(:group_membership, group: create(:group, name: "Payroll"), user: reviewer)

      body = directory_get(api_v1_directory_user_path(reviewer.p_id))

      expect(body).to include("groups" => ["krater-reviewers"], "roles" => ["reviewer"])
    end

    it "is not found for a user the app may not serve" do
      directory_get(api_v1_directory_user_path(create(:user, :verified, :accepted_code_of_conduct).p_id))

      expect(response).to have_http_status(:not_found)
    end

    it "is not found for an unknown sub" do
      directory_get(api_v1_directory_user_path("PWL0000000000"))

      expect(response).to have_http_status(:not_found)
    end

    it "marks a user who can no longer sign in as inactive" do
      ApplicationRoleAssignment.create!(role: role, assignee: reviewer)
      reviewer.update_column(:locked_at, Time.current) # rubocop:disable Rails/SkipsModelValidations

      expect(directory_get(api_v1_directory_user_path(reviewer.p_id))).to include("active" => false)
    end
  end

  describe "GET /api/v1/directory/users" do
    it "lists users who hold a role, directly or through a group" do
      direct = create(:user, :verified, :accepted_code_of_conduct)
      ApplicationRoleAssignment.create!(role: role, assignee: direct)

      body = directory_get(api_v1_directory_users_path, params: { role: "reviewer" })

      expect(body["users"].pluck("sub")).to contain_exactly(reviewer.p_id, direct.p_id)
    end

    it "lists members of a linked group" do
      body = directory_get(api_v1_directory_users_path, params: { group: "krater-reviewers" })

      expect(body["users"].pluck("sub")).to eq([reviewer.p_id])
    end

    it "uses the app's own name for the group, in place of the slug" do
      AppGroupName.create!(application:, group: reviewers, claim_name: "judges")
      application.update!(uses_group_claim_names: true)

      expect(directory_get(api_v1_directory_users_path, params: { group: "judges" })["users"].pluck("groups")).to eq([["judges"]])
      directory_get(api_v1_directory_users_path, params: { group: "krater-reviewers" })
      expect(response).to have_http_status(:not_found)
    end

    it "lists members of a group inside the linked group, in both lists" do
      inner = create(:user, :verified, :accepted_code_of_conduct)
      team = create(:group, :team)
      GroupNesting.create!(child_group: team, parent_group: Group.find_by!(slug: "krater-reviewers"))
      create(:group_membership, group: team, user: inner)

      by_group = directory_get(api_v1_directory_users_path, params: { group: "krater-reviewers" })
      by_role = directory_get(api_v1_directory_users_path, params: { role: "reviewer" })

      expect(by_group["users"].pluck("sub")).to contain_exactly(reviewer.p_id, inner.p_id)
      expect(by_role["users"].pluck("sub")).to include(inner.p_id)
    end

    it "is not found for a group that is not linked to the app" do
      create(:group, name: "Payroll")

      directory_get(api_v1_directory_users_path, params: { group: "payroll" })

      expect(response).to have_http_status(:not_found)
    end

    it "is not found for a role of another app" do
      directory_get(api_v1_directory_users_path, params: { role: "owner" })

      expect(response).to have_http_status(:not_found)
    end

    it "needs exactly one of role or group" do
      directory_get(api_v1_directory_users_path)
      expect(response).to have_http_status(:bad_request)

      directory_get(api_v1_directory_users_path, params: { role: "reviewer", group: "krater-reviewers" })
      expect(response).to have_http_status(:bad_request)
    end
  end

  describe "GET /api/v1/directory/users?patch=&patch_role=" do
    let(:viewer_role) { Patch.find_by!(slug: "ganymede").roles.create!(key: "krater:reviewer", name: "Reviewer") }

    # A user the restricted app may serve (an access grant).
    def servable_user
      create(:user, :verified, :accepted_code_of_conduct).tap { |user| ApplicationAccessGrant.create!(application:, grantee: user) }
    end

    def patch_get(patch: "ganymede", key: "krater:reviewer", token: app_token)
      directory_get(api_v1_directory_users_path, token:, params: { patch:, patch_role: key })
    end

    before do
      application.update!(scopes: "openid profile groups roles directory patches",
                          patch: create(:patch, slug: "ganymede", name: "Project Ganymede"))
    end

    it "lists users who hold the patch role directly or through an active group membership" do
      direct = servable_user
      PatchRoleAssignment.create!(role: viewer_role, assignee: direct)
      finance = create(:group, name: "Finance")
      member = servable_user
      create(:group_membership, group: finance, user: member)
      expired = servable_user
      create(:group_membership, group: finance, user: expired, expires_at: 1.hour.from_now)
      PatchRoleAssignment.create!(role: viewer_role, assignee: finance)
      servable_user

      travel 2.hours do
        body = patch_get

        expect(response).to have_http_status(:ok)
        expect(body["users"].pluck("sub")).to contain_exactly(direct.p_id, member.p_id)
        expect(body["users"].first.keys).to include("sub", "patches")
      end
    end

    it "lists the patch leads for the key lead" do
      lead = servable_user
      RoleGrants.grant!(lead, "patch_lead", scope: "ganymede", reason: "spec")
      revoked = servable_user
      RoleGrants.grant!(revoked, "patch_lead", scope: "ganymede", reason: "spec")
      RoleGrants.revoke!(revoked, "patch_lead", scope: "ganymede", reason: "spec")

      expect(patch_get(key: "lead")["users"].pluck("sub")).to eq([lead.p_id])
    end

    it "leaves out a holder the app may not serve" do
      PatchRoleAssignment.create!(role: viewer_role, assignee: create(:user, :verified, :accepted_code_of_conduct))

      expect(patch_get["users"]).to eq([])
    end

    it "is forbidden for an app whose scopes do not list patches" do
      application.update!(scopes: "openid profile groups roles directory")

      patch_get

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["error"]).to eq("insufficient_scope")
    end

    it "is not found for another patch, for an app with no patch, and for an unknown role key" do
      create(:patch, slug: "europa").roles.create!(key: "krater:reviewer", name: "Reviewer")
      viewer_role

      patch_get(patch: "europa")
      expect(response).to have_http_status(:not_found)

      patch_get(key: "krater:nobody")
      expect(response).to have_http_status(:not_found)

      application.update!(patch: nil)
      patch_get
      expect(response).to have_http_status(:not_found)
    end

    it "needs patch_role with patch, and no other filter" do
      directory_get(api_v1_directory_users_path, params: { patch: "ganymede" })
      expect(response).to have_http_status(:bad_request)

      directory_get(api_v1_directory_users_path, params: { patch_role: "lead" })
      expect(response).to have_http_status(:bad_request)

      directory_get(api_v1_directory_users_path, params: { patch: "ganymede", patch_role: "lead", role: "reviewer" })
      expect(response).to have_http_status(:bad_request)
    end
  end

  describe "authentication" do
    let(:path) { api_v1_directory_user_path(reviewer.p_id) }

    it "refuses a request without a token" do
      get path

      expect(response).to have_http_status(:unauthorized)
    end

    it "refuses a token without the directory scope" do
      directory_get(path, token: app_token(scopes: "profile"))

      expect(response).to have_http_status(:forbidden)
    end

    it "refuses a user's token, even with the directory scope" do
      token = Doorkeeper::AccessToken.create!(application: application, resource_owner_id: reviewer.id, scopes: "directory")

      directory_get(path, token: token.plaintext_token)

      expect(response).to have_http_status(:forbidden)
    end

    it "refuses an app that is not allowed the directory scope" do
      other = Doorkeeper::Application.create!(name: "Other", redirect_uri: "https://other.example.com/cb", scopes: "openid profile")

      directory_get(path, token: app_token(other))

      expect(response).to have_http_status(:forbidden)
    end

    it "refuses an app with no scope list, which may ask for any scope" do
      other = Doorkeeper::Application.create!(name: "Other", redirect_uri: "https://other.example.com/cb")

      directory_get(path, token: app_token(other))

      expect(response).to have_http_status(:forbidden)
    end

    it "issues a directory token through client_credentials" do
      post oauth_token_path, params: { grant_type: "client_credentials", scope: "directory" },
                             headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials(application.uid, application.plaintext_secret) }
      token = response.parsed_body.fetch("access_token")

      directory_get(path, token: token)

      expect(response).to have_http_status(:ok)
    end
  end
end
