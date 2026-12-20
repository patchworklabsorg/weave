# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Patchwork Labs Identity Provider (IDP) - An OAuth 2.0 authorization server and identity management system built with Rails 8.0. This application provides user authentication, authorization, profile management, and OAuth 2.0 provider capabilities for the Patchwork Labs ecosystem.

## Commands

`bin/dev` (all services), `bin/rails test`, `rspec` (both suites coexist), `bin/rubocop`, `bin/brakeman --no-pager`, `bin/rails zeitwerk:check`, `bin/rails db:migrate`, `bundle exec annotaterb models` (run after every migration), `bun run build`, `bin/rails tailwindcss:build`.

Dev admin tools: `/flipper`, `/blazer`, `/admin/jobs` (Mission Control), `/letter_opener`.

## Architecture

- This app is an OAuth 2.0 server on Doorkeeper. Custom extensions (userinfo and others) live in `app/controllers/oauth/`. Redirect URIs are strictly validated.
- Business logic lives in service objects (`app/services/`), not controllers or models.
- **Always create a serializer** (`app/serializers/`, Jbuilder) for a model exposed through the API. Never return raw ActiveRecord objects.
- **Public IDs**: all public-facing IDs use `encoded_ids` (`user.pd_id`, `User.find_by_pd_id`), never database primary keys.
- **Soft delete**: models use `acts_as_paranoid`. Default scopes hide deleted rows; use `.with_deleted` or `.only_deleted`.
- `strong_migrations` is on. Follow the suggested safe alternative; never disable a check without understanding the risk.
- Secrets in the database use Lockbox. Rate limiting is in `config/initializers/rack_attack.rb`.

### Webhooks System
Services register webhooks for the events in `Service::Webhook::EVENT_TYPES` (users, sessions, group memberships). Models call `WebhookDispatcher.emit(event, data)`, which writes a `WebhookDelivery` per active webhook in the same transaction. `DeliverWebhookJob` sends the signed POST, retries, and checks the URL with `WebhookUrlGuard` (SSRF). Build payloads in `WebhookPayloads`, and add a new event to `EVENT_TYPES` first. Payload and signature format: `docs/WEBHOOKS.md`.

Admins manage services, API keys and webhooks at `/admin/services` (changes and signing secrets: superadmin only). The webhook page shows the delivery log.

Feature flags use Flipper (`Flipper.enabled?(:name, current_user)`).

Routes are RESTful. Both RSpec (`spec/`) and Minitest (`test/`) coexist: follow the pattern of the thing under test. System tests use Capybara + Selenium.

### Audit Logging
All console access is audited via Console1984. In production and staging, `bin/rails console` and `bin/rails dbconsole` wait until the person who started them signs them in at `/admin/console_access`, and the session is recorded under that person. The app's database role (`weave_app`) cannot delete or rewrite the audit tables. `dbconsole` opens an audited SQL console, not psql. Details: `docs/CONSOLE_ACCESS.md`. Reviewers read the sessions at `/admin/console` (Audits1984).


## UI
Weave is the reference implementation of the Patchwork design system. Read `docs/UI.md` before you touch a view.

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

## Deployment
Production runs as Docker containers on the `alastor` NixOS host. The image is built on Ruby Alpine (`Dockerfile`). Thruster handles HTTP acceleration inside the image.

- The infra repo (`~/dev/infra`, module `modules/weave/default.nix`) defines the containers. Deploy infra changes with `deploy .#alastor --skip-checks`. Never add `--remote-build`: alastor has `max-jobs = 0` and refuses every build, so remus builds the closure and copies it.
- Production deploys are manual: `bin/deploy-local` (primary) or `gh workflow run deploy.yml` (fallback). A push to `main` does not deploy production.
- Runtime env vars (for example `RAILS_MASTER_KEY`, `MAPBOX_ACCESS_TOKEN`) live in the agenix secrets `secrets/weave-env.age` and `secrets/weave-staging-env.age` in the infra repo, not in this repo. A container reads its env file only at start, so restart the service after a secret change.

Staging (`weave-staging.patchworklabs.org`) runs the production image with `RAILS_ENV=production` plus `WEAVE_ENV=staging` and `APP_HOST`. It deploys on every push to `main` (`.github/workflows/deploy-staging.yml`). Read the deployment and host through `Weave.staging?` / `Weave.host` / `Weave.url` (`lib/weave.rb`), never `Rails.env.staging?` or a hardcoded host. Details: `docs/STAGING.md`.

Health check endpoint: `GET /up`
