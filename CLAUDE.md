# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Patchwork Labs Identity Provider (IDP) - An OAuth 2.0 authorization server and identity management system built with Rails 8.0. This application provides user authentication, authorization, profile management, and OAuth 2.0 provider capabilities for the Patchwork Labs ecosystem.

## Development Commands

### Running the Application
```bash
bin/dev                          # Start all services (web, CSS watch, JS watch via Procfile.dev)
bin/rails server                 # Rails server only
bin/rails console                # Interactive console
```

### Testing
```bash
bin/rails test                   # Run Minitest suite
bundle exec rspec spec/models/user_spec.rb  # Run the specs for your change (CI runs the full suite)
bin/rails test test/models/user_test.rb  # Single test file
```

### Code Quality
```bash
bin/rubocop                      # Lint Ruby code (Rails Omakase + custom rules)
bin/rubocop -A                   # Auto-fix safe offenses
bin/brakeman --no-pager         # Security vulnerability scan
bin/rails zeitwerk:check         # Verify autoloading configuration
```

### Database
```bash
bin/rails db:migrate             # Run pending migrations
bin/rails db:rollback            # Rollback last migration
bundle exec annotaterb models    # Update model schema annotations (run after migrations)
```

### Assets
```bash
bun install                      # Install JavaScript dependencies
bun run build                    # Build JavaScript (Rollup via bun)
bin/rails tailwindcss:build      # Build Tailwind CSS
bin/rails tailwindcss:watch      # Watch and rebuild CSS
bin/rails assets:precompile      # Production asset compilation
```

### Admin Tools (Development)
- Flipper (Feature Flags): http://localhost:3000/flipper
- Blazer (BI Dashboard): http://localhost:3000/blazer
- Mission Control (Jobs): http://localhost:3000/admin/jobs
- Letter Opener (Email Preview): http://localhost:3000/letter_opener

## Architecture

### OAuth 2.0 Provider
This application is a complete OAuth 2.0 authorization server built on Doorkeeper. Key endpoints:

- Authorization: `GET /oauth/authorize` - Authorization code flow entry point
- Token Exchange: `POST /oauth/token` - Exchange authorization codes for access tokens
- UserInfo: `GET /oauth/userinfo` - RFC 7662 user information endpoint
- Introspection: `POST /oauth/introspect` - Token introspection
- Revocation: `POST /oauth/revoke` - Revoke access/refresh tokens
- Discovery: `GET /.well-known/oauth-authorization-server` - RFC 8414 metadata

Supported flows: Authorization Code with PKCE, Client Credentials, Refresh Token

Weave is also a SAML 2.0 identity provider for apps that accept only SAML: `GET /saml/metadata`, `GET` and `POST /saml/sso`. A SAML app is an `oauth_applications` row with a `saml_service_providers` row, behind the `saml_idp` flag. Read `docs/SAML.md`.

### Controller Organization
- **Public Routes**: `auth_controller.rb`, `users_controller.rb`, `home_controller.rb`
- **Admin Namespace** (`app/controllers/admin/`): User management, OAuth app management, services, webhooks
- **API Namespace** (`app/controllers/api/`): Programmatic access endpoints
- **OAuth** (`app/controllers/oauth/`): Custom OAuth extensions (userinfo, etc.)
- **Webhooks** (`app/controllers/webhooks/`): Service webhook receivers

### Service Pattern
Business logic lives in service objects (`app/services/`), not controllers or models. Controllers should be thin, delegating complex operations to services.

Example: `SlackService` handles Slack API interactions, `SyncUserToSlackJob` orchestrates profile sync workflow.

### Model Serializers
**Always create serializers for models exposed via API** (`app/serializers/`). Use Jbuilder for JSON API responses. Never return raw ActiveRecord objects from API endpoints.

### Public ID System
Uses `encoded_ids` gem for Stripe-style public IDs (e.g., `user_01HQXYZ...`). All public-facing IDs use this format instead of database primary keys.

Access via:
- `user.pd_id` - Returns encoded public ID
- `User.find_by_pd_id(id)` - Find by public ID

### Soft Deletions
Models use `acts_as_paranoid` for soft deletion. Records are never hard-deleted; they're marked with `deleted_at` timestamp.

- Default scopes automatically exclude soft-deleted records
- Use `.with_deleted` to include soft-deleted records
- Use `.only_deleted` to query only soft-deleted records

### Background Jobs
Uses Solid Queue (database-backed Active Job adapter). Jobs live in `app/jobs/`.

- Keep jobs idempotent
- Handle failures gracefully with retries
- Monitor via Mission Control at `/admin/jobs`

### Onboarding
Each signup source (`/signup`, `/join/:slug`) is a class in `app/services/onboarding_scenarios/`: form fields, Slack access, channels and welcome messages. A join page is public and gives no role. Every Slack invite goes through `InviteToSlackJob`. Details: `docs/ONBOARDING.md`.

### Webhooks System
Services register webhooks for the events in `Service::Webhook::EVENT_TYPES` (users, sessions, group memberships). Models call `WebhookDispatcher.emit(event, data)`, which writes a `WebhookDelivery` per active webhook in the same transaction. `DeliverWebhookJob` sends the signed POST, retries, and checks the URL with `WebhookUrlGuard` (SSRF). Build payloads in `WebhookPayloads`, and add a new event to `EVENT_TYPES` first. Payload and signature format: `docs/WEBHOOKS.md`.

Admins manage services, API keys and webhooks at `/admin/services` (changes and signing secrets: superadmin only). The webhook page shows the delivery log.

### Groups
A group is a `team` or an `access` group (apps link only to access groups), and groups can be inside groups. App access reads effective memberships (`user.effective_groups`); waivers and patch roles read direct ones (`user.groups`). `GroupGraph` keeps the derived tables right from model callbacks, so never use `update_all`, `delete_all` or `update_column` on group memberships or nestings. Who may see or manage a group is a `GroupGrant`: ask `GroupPermissions`. Details: `docs/GROUPS.md`.

### Session Revokers
When a member loses access to an OAuth app, `AppSessionCheck` finds the open `AppSignIn` and `CallRevokerJob` tells the app to end its own session. `RevokeLostAppAccessJob` runs the check after a change, so start that job from any new place that can take access away. Use `AppAccess.usable?` (not `permitted?` alone) to ask if a member may use an app now. Outbound requests to an admin-typed URL go through `OutboundPost`. Details: `docs/SESSION_REVOKERS.md`.

### Account merges
A superadmin merges a duplicate account at `/admin/account_merges` (`AccountMerges`, `docs/ACCOUNT_MERGES.md`). When you add a column that points at a user, add it to `AccountMerges::REPOINT` or `UNIQUE`, or to a list in `spec/services/account_merges_spec.rb`. That spec fails until you do. Look up a Weave ID that comes from outside with `User.for_weave_id`, which follows merges.

### Database Migrations
Uses `strong_migrations` gem to catch dangerous migration patterns. If a migration is flagged:
- Read the error message carefully
- Follow the suggested safe alternative
- Never disable safety checks without understanding the risk

After migrations, always run: `bundle exec annotaterb models`

Two migrations with the same version or the same name stop the staging deploy. `bin/check-migration-versions` finds them, and CI runs it on the merge with `main` and again in the merge queue. If it fails, change the migration that is not on `main`: roll it back first if your database ran it, then merge `main`, rename the file and migrate.

### Authorization
Pundit policies decide who may do what, and every default is a refusal (`ApplicationPolicy`). The policy user is always a `User`. Capability rules that a service owns (`RoleGrants`, `KnotGrants`, `KnotChanges`, `DeletionReview`) stay there, and the policy asks the service.

- Admin panel: policies live in `app/policies/admin/`. `Admin::BaseController` looks them up there (`authorize @group` asks `Admin::GroupPolicy`), and raises an error when an action did not authorize. Authorize in a `before_action`, after the record loads. A page with no record uses `authorize :page, :name?` (`Admin::PagePolicy`). Override `refusal` to say where a refused admin goes and why.
- Views never test a role. Use `admin_tool record, :query? do` or `admin_policy(record).query?` (`AdminPolicyHelper`), so a button shows only when the action is allowed.
- The identity area (`app/controllers/identity/`) still uses the rules in its services and concerns.

### Security Considerations
- All user passwords use BCrypt hashing
- Sensitive data encrypted with Lockbox
- User emails, phone numbers, birthdays and addresses are ciphertext in the database. Look an email up whole with `find_by(email:)` or `User.search`. SQL can't match a part of it or compare birthdays: load the rows and compare in Ruby
- Admins see a member's legal name, birthday, phone number, guardian contact and session locations only after a break-glass with a reason (`SensitiveDataAccess`, `docs/SENSITIVE_DETAILS.md`). Gate a new sensitive field in the admin panel the same way
- Rate limiting via Rack::Attack (configured in `config/initializers/rack_attack.rb`)
- OAuth redirect URIs are strictly validated

### Step-up
A sensitive self-service action needs fresh proof of identity, not only a live session: add it to `StepUp::ACTIONS`, call `require_step_up(:action, return_to:)` in a `before_action`, and `consume_step_up!` after an action that cannot be undone. Details: `docs/STEP_UP.md`.

### Feature Flags
Use Flipper for feature rollouts. Check flags with:
```ruby
if Flipper.enabled?(:feature_name, current_user)
  # New feature code
end
```

Manage flags at `/flipper` in development.

## Key Conventions

### Routing
RESTful routes are strongly preferred. Nested resources follow Rails conventions:
```ruby
resources :services do
  resources :keys, controller: "service_keys"
  resources :webhooks, controller: "service_webhooks"
end
```

### Model Concerns
Shared model behavior lives in `app/models/concerns/`. Examples:
- Encryptable data patterns
- Common scopes
- State machine definitions (via AASM gem)

### Testing Structure
Both RSpec (`spec/`) and Minitest (`test/`) coexist. New tests should follow the existing pattern for the model/controller being tested.

System tests use Capybara + Selenium WebDriver.

CI runs the full RSpec suite on each pull request and on `main` (the `rspec` job, split over eight machines with four processes each by `bin/spec-shard`). Do not run the full suite on your own machine. Run only the spec files for your change, in one process. When several sessions share the machine, each worktree has test databases of its own (`config/database.yml`; the first test run makes them, and `RAILS_ENV=test bin/rails db:drop` removes them with the worktree, but not the numbered copies of a parallel Minitest run, which end in `_0`, `_1` and so on: remove those with `dropdb`), so runs do not deadlock, but they share the CPU: take turns with `lockf -k /tmp/weave-rspec.lock bundle exec rspec <files>`. A run of 40 spec files or more takes a lock of its own and waits for another big run (`spec/support/big_run_lock.rb`), so start it in the background.

### Audit Logging
An admin edit to a user needs a reason. Call `AdminActivity.record!` in the same transaction as the change: it writes a `public_activity` event with the admin, the reason and the names of the changed fields, never the values. Admins read the events at `/admin/audit_log`. PaperTrail keeps the field-level diff, with the IP and user agent of the request. `MemberActivity` picks what a member sees on `/activity`: it never shows the admin, the reason or an impersonation. The events stay after an account is deleted, without the link to the person.

All console access is audited via Console1984. In production and staging, `bin/rails console` and `bin/rails dbconsole` wait until the person who started them signs them in at `/admin/console_access`, and the session is recorded under that person. The app's database role (`weave_app`) cannot delete or rewrite the audit tables. `dbconsole` opens an audited SQL console, not psql. Details: `docs/CONSOLE_ACCESS.md`. Reviewers read the sessions at `/admin/console` (Audits1984).

## UI
Weave is the reference implementation of the Patchwork design system. Read `docs/UI.md` before you touch a view. The guide (principles, tokens, components, icons) is in internal-docs under `design/`.

- Tokens and component classes: `app/assets/tailwind/application.css`. Use token utilities (`bg-paper`, `text-ink-soft`, `border-hairline`), never a hex, a raw Tailwind palette color or an inline `style=""`.
- Helpers: `page_header`, `badge`, `nav_link`, `empty_state`, `form_errors`, `copy_button`, `avatar`, `dl_row` (`app/helpers/ui_helper.rb`), `time_label` (`app/helpers/time_helper.rb`) and `icon(:name)` (Lucide, `app/helpers/icon_helper.rb`). No emoji in the interface.
- Every date and time goes through `time_label`. Never call `strftime`, `to_fs`, `l` or `time_ago_in_words` in a view.
- The public identifier is the "Weave ID" in every label and message. Not "PWL ID", not "P_ID".
- One `btn-primary` per rendered page: the main safe action, never a destructive or high-risk one. Danger actions confirm first. A form with `data: { turbo: false }` confirms through the `confirm-submit` controller, because Turbo ignores `data-turbo-confirm` on it.
- Every page works at 390px and in dark mode, and with the keyboard: the skip link and `id="main"` stay in every layout, focus is an outline, a drawer moves focus in and out, a wide table sits in `.table-wrap`.
- Copy: sentence case for labels and buttons, no title case. Flash notices read as plain sentences ("The group was updated.", not "Group was successfully updated."). Optional fields say "(optional)" in the label; required fields carry no marker.
- Long optional blocks (addresses, integration notes) fold into `<details class="card">` with the `.card-header` as the `<summary>`.
- Every page has `content_for :title`. Admin pages go in the sidebar (`shared/_sidebar`) and the command bar (`shared/_command_bar`).
- `spec/ui/view_conventions_spec.rb` enforces the rules a file scan can hold. Run it before you commit a view. When you add a rule to `docs/UI.md`, add a check there too.
- Before a UI pull request, look at every changed page at 1280 and 390 wide, light and dark, and tab through it once. Screenshots in the PR body.

## Merging
`main` has a merge queue. `gh pr merge <N> --squash` adds the PR to the queue, and GitHub tests it on top of the latest `main` before it merges. The command returns before the merge: check that `gh pr view <N> --json state` says `MERGED`. Do not update the branch only because `main` moved: do it for a conflict or a failed queue check. A new required check must also run on `merge_group`, or the queue stops.

## Deployment
Production runs as Docker containers on the `alastor` NixOS host. The image is built on Ruby Alpine (`Dockerfile`). Thruster handles HTTP acceleration inside the image.

- The infra repo (`~/dev/infra`, module `modules/weave/default.nix`) defines the containers. Deploy infra changes with `deploy .#alastor --skip-checks`. Never add `--remote-build`: alastor has `max-jobs = 0` and refuses every build, so remus builds the closure and copies it.
- Production deploys are manual: `bin/deploy-local` (primary) or `gh workflow run deploy.yml` (fallback). A push to `main` does not deploy production.
- Runtime env vars (for example `RAILS_MASTER_KEY`, `MAPBOX_ACCESS_TOKEN`) live in the agenix secrets `secrets/weave-env.age` and `secrets/weave-staging-env.age` in the infra repo, not in this repo. A container reads its env file only at start, so restart the service after a secret change.

Staging (`weave-staging.patchworklabs.org`) runs the production image with `RAILS_ENV=production` plus `WEAVE_ENV=staging` and `APP_HOST`. It deploys on every push to `main` (`.github/workflows/deploy-staging.yml`). Read the deployment and host through `Weave.staging?` / `Weave.host` / `Weave.url` (`lib/weave.rb`), never `Rails.env.staging?` or a hardcoded host. Details: `docs/STAGING.md`.

Health check endpoint: `GET /up`
