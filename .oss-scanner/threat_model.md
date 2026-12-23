# Weave threat model

## What the project does

Weave is the identity provider for Patchwork Labs. It is a Rails 8 app that signs members in to other apps in two ways:
as an OAuth 2.0 and OpenID Connect server (Doorkeeper and doorkeeper-openid_connect), and as a SAML 2.0 identity
provider. Every Patchwork Labs app signs in through Weave, and Google Workspace can use it as its sign-in provider. A
flaw in Weave can give access to every app that trusts it, internal servers and finance tools included.

Weave also verifies identity. It stores encrypted images of government IDs for a short time, and it holds birthdays,
addresses, phone numbers and guardian contacts. Some members are under 18.

`SECURITY.md` tells people how to report a problem. The main flows are in `docs/`: `OAUTH.md`, `SAML.md`, `PASSKEYS.md`,
`TWO_FACTOR.md`, `STEP_UP.md`, `EMAIL_CHANGE.md`, `KYC.md`, `GUARDIAN_CONSENT.md`, `GROUPS.md`, `ACCOUNT_MERGES.md`,
`SENSITIVE_DETAILS.md`, `SESSION_REVOKERS.md`, `WEBHOOKS.md` and `ACTIVE_DIRECTORY.md`.

## Who the attacker is

- An unauthenticated person on the Internet.
- A signed-in member who tries to act as another member, or to get a role, a group or app access they were not given.
- A member who makes their own OAuth app (`/developer/apps`). Any member can, and no admin approves it.
- A registered OAuth client or SAML app that tries to get more scopes or attributes, or tokens for another client.
- A service with an API key that tries to read or write more than its endpoints allow.
- A person with a link from an email: a magic link, an email confirmation or email change link, a guardian consent link
  or an account merge link.
- A person who has a member's first factor (the inbox or the password) but not the second factor.
- A staff member who goes past their own level. See below.

### How far staff are trusted

Staff are not one trust level. These limits are security boundaries, and a way past one is in scope:

- A person with no admin role must not reach `/admin` or an engine mounted there.
- An admin must not act on an account at or above their own level, or do what only a superadmin or an owner may do.
- The admin role does not open the identity area (`/identity/*`), and an identity team member needs no admin role.
- One person alone must not open a sealed ID image, sign off their own request, or give themselves an identity role.
- An admin who impersonates a member must not change how that member signs in, or open the identity area.
- Staff must not see a member's sensitive details without a record of it (`SensitiveDataAccess`).

A superadmin who uses Blazer, and a person with a shell on the host, can read the database. We accept that.

## Where untrusted input enters

- OAuth and OIDC: `/oauth/authorize`, `/oauth/token`, `/oauth/introspect`, `/oauth/revoke`, `/oauth/userinfo`,
  WebFinger, and the discovery documents. Custom controllers are in `app/controllers/oauth/`.
- SAML: `/saml/sso` takes XML from anyone, by GET (deflated) and by POST with no CSRF token. `/saml/sso/resume`
  answers. A superadmin can paste or upload the metadata of an app. The code is in `app/controllers/saml/` and
  `app/services/saml/`.
- Sign-in: `/login`, password sign-in, magic links (`/auth/magic_link/*`), passkeys (`/auth/passkey*`), the second
  factor (`/login/attempts/:id`), step-up (`/step_up`), logout and sessions (`SessionAuthenticator`).
- Sign-up (`/signup`, `/join/:slug`), profile, email addresses, password change and expired password pages.
- Pages where the token in the URL is the only proof: `/guardian/:token`, `/account_merge/:token`,
  `/email_change/:token`, `/confirm_email/:token` and `/emails/confirm/:token`.
- ID and residency documents at `/verification`: JPEG, PNG, HEIC and PDF files, which libvips and `pdftoppm` parse
  (`IdDocumentConverter`).
- Developer apps: the app name, redirect URIs, scopes and collaborator emails at `/developer/*`.
- Groups, app owners and access requests: `/groups/*`, `/apps/:app_id/*` and `/access_requests/*`.
- The OAuth answer from GitHub when a member links a social profile: `/auth/github/callback`.
- Slack onboarding steps under `/slack`, and profile photos and avatars under `/user/:p_id/*`.
- `/api/v1/*`: the programmatic API. A service sends its key in `X-Api-Key`.
- Signed requests at `/webhooks/slack/*` (`SlackSignatureVerification`) and `/webhooks/didit`
  (`DigitalIdProvider::Didit`).
- `/admin/*`: guarded by `AdminConstraint`. Blazer, Flipper, Mission Control and Audits1984 are mounted there and have
  no authentication of their own. Blazer is for superadmins only.
- URLs that Weave calls: service webhooks and session revokers. A superadmin types them, and `WebhookUrlGuard` must keep
  the request away from internal addresses.
- Answers from Active Directory (LDAPS), Didit, Slack and GitHub.

## Components that matter most

1. Sign-in: `SessionAuthenticator`, `LoginAttempt`, `TwoFactor`, `StepUp`, magic links, passkeys, passwords, email
   change, impersonation and session revocation.
2. OAuth and OIDC: redirect URI checks, PKCE, consent, scopes and app scopes, token and ID token issue, introspection
   and revocation.
3. SAML: request checks (`Saml::RequestValidator`, `Saml::StrictXml`), the signed response, its audience, and the rule
   that Weave posts only to the stored ACS URL. No OAuth endpoint may work for a SAML app.
4. App access: `AppAccess` makes the same decision for OAuth and SAML. It reads groups inside groups (`GroupGraph`),
   grants, roles, age, guardian consent and identity checks. A loss of access must revoke the tokens.
5. Authorization: `AdminConstraint`, the Pundit policies, `GroupPermissions`, `RoleGrants` and `IdentityGovernance`.
6. ID images and key custody: `IdDocumentVault`, `BreakGlass` and `KeyCustody`. A sealed image opens only when two key
   holders approve with their hardware keys, and each opening sends notices that nobody can skip.
7. Identity results: `VerificationFlow`, `DigitalIdProvider`, `GuardianIdCheck` and `KnotLinker`. A member must not be
   able to verify themselves, or change the result.
8. Developer apps: the scopes a developer may pick (`OauthAppScopes`), and who owns or manages an app.
9. Guardian consent and the minimum age rule.
10. Account merges and deletion: a merge needs both owners, and a deletion must remove the member's data.
11. Encrypted data (Lockbox, blind indexes), the write-only `DemographicsVault`, and public ids (`encoded_ids`).
12. Signature checks on the Slack and Didit webhooks, and `WebhookUrlGuard`.

## Components that matter least

- The marketing and home pages.
- Rake tasks and `bin/` scripts.
- The Rails console. Its audit log matters (`docs/CONSOLE_ACCESS.md`), but a person needs a shell on the host first.

## How to exercise it

Run `weave-services-start` first. Then run tests from `/src`, for example:

```sh
# OAuth and OpenID Connect
bundle exec rspec spec/requests/oauth/
# SAML
bundle exec rspec spec/requests/saml_sso_spec.rb spec/requests/oauth_saml_row_refused_spec.rb spec/services/saml
# Sign-in
bundle exec rspec spec/requests/magic_link_sign_in_spec.rb spec/requests/two_factor_sign_in_spec.rb \
  spec/requests/step_up_spec.rb spec/requests/email_change_spec.rb
# Staff limits
bundle exec rspec spec/requests/admin_authorization_spec.rb spec/requests/impersonation_gate_spec.rb
# Identity
bundle exec rspec spec/requests/identity_verification_spec.rb spec/requests/digital_id_verification_spec.rb \
  spec/services/break_glass_spec.rb spec/services/key_custody
# Developer apps
bundle exec rspec spec/requests/developer_apps_spec.rb spec/requests/developer_app_collaborators_spec.rb
# Outbound calls
bundle exec rspec spec/services/webhook_url_guard_spec.rb spec/services/revokers
```

RSpec (`spec/`) holds almost all of the tests, and Minitest (`test/`) holds a few. Request specs drive the full
middleware stack. The test environment uses a throwaway Lockbox key and generates its own signing keys.

Some features are behind a Flipper flag or need provider keys, and are off until a spec turns them on: SAML
(`saml_idp`), session revokers (`session_revokers`) and the digital ID check. Treat them as on.

## How we rate severity

- Critical: authentication bypass; signing in as another member; forging or stealing an access token, refresh token, ID
  token or SAML response; a person with no admin role reaching `/admin` or a mounted engine; opening a sealed ID image
  without two key holders; remote code execution (file parsers included); SQL injection.
- High: getting past the second factor or a step-up with only the first factor; an admin getting superadmin, owner or
  identity team rights; a member getting a role, group or app access they were not given; an OAuth client getting scopes
  it was not granted; redirect URI or ACS URL bypass that leaks a code, token or response; a false identity
  verification; reading another member's ID image, birthday, address, phone number, guardian contact or demographic
  answers; impersonation or an image opening that is not recorded; session revocation that does not revoke; stored XSS;
  Slack or Didit signature bypass; SSRF that reaches an internal address.
- Medium: guardian consent bypass for a member under 18; minimum age bypass; staff seeing sensitive details with no
  record; a member learning their own or another Thread Count; account enumeration that shows private data; reflected
  XSS; CSRF on a state-changing action; open redirect.
- Low: information disclosure with no private data; issues that need a non-default configuration. A feature behind a
  Flipper flag, or one that needs provider keys, does not count as non-default. Rate it as if it is on.

## Reports and patches

- Name the controller, service or initializer, and the route.
- Say who the attacker is: a visitor, a member, a developer, a service, or which staff role.
- Reproduce with a request spec in `spec/requests/`.
- Keep a patch small and follow `CLAUDE.md`.

## Do not report

- Denial of service and volume-based attacks.
- Missing security headers or rate limits with no exploit.
- Bugs in Slack, Google, GitHub, Didit or other third-party services.
- Findings in third-party gems. Report a bug in how Weave calls them.
- These known limits, which the docs explain:
  - Weave does not check the signature of a SAML request. It answers only to the stored ACS URL.
  - Weave can't end a session inside a SAML app, or in an OAuth app that has no session revoker.
  - A guardian link proves only that someone reads that inbox.
  - An ID image that waits for pre-review is encrypted with the server key (Lockbox), not with the key holders' key.
  - The browser that runs a key ceremony, or opens an image after break-glass, sees the plain data.
  - A person who holds the demographics private key and the database can read the answers.
