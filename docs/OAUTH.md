# OAuth 2.0 Provider Documentation

This Identity Provider (IDP) application uses [Doorkeeper](https://github.com/doorkeeper-gem/doorkeeper) to provide OAuth 2.0 authorization server functionality.

An app signs members in through OAuth or through SAML 2.0, never both. This page is about OAuth apps. For SAML apps, see [SAML.md](SAML.md).

## Features

- **OAuth 2.0 Compliance**: Full RFC 6749 compliant authorization server
- **Multiple Grant Types**: Support for Authorization Code, Client Credentials, and Refresh Token flows
- **Scope-based Access Control**: Fine-grained permissions with scopes (profile, email, admin)
- **Token Management**: Access token generation, refresh, and revocation
- **Discovery Endpoints**: Standard OAuth 2.0 and OpenID Connect discovery support
- **PKCE Support**: Enhanced security for public clients

## OAuth 2.0 Endpoints

### Discovery Endpoints

- **OAuth 2.0 Server Metadata**: `GET /.well-known/oauth-authorization-server`
  - RFC 8414 compliant discovery endpoint
  - Returns server capabilities and endpoint URLs

- **OpenID Connect Discovery**: `GET /.well-known/openid-configuration`
  - OpenID Connect discovery endpoint
  - Returns OIDC-specific metadata

### Authorization Endpoints

- **Authorization Endpoint**: `GET /oauth/authorize`
  - Used to obtain authorization from the resource owner
  - Supports authorization code and implicit grant types

- **Token Endpoint**: `POST /oauth/token`
  - Used to exchange authorization codes for access tokens
  - Used to refresh access tokens
  - Used for client credentials grant

### Token Management

- **Revocation Endpoint**: `POST /oauth/revoke`
  - Revoke access or refresh tokens

- **Introspection Endpoint**: `POST /oauth/introspect`
  - Inspect token metadata and validity

- **Token Info**: `GET /oauth/token/info`
  - Get information about the current access token

### Resource Endpoints

- **UserInfo Endpoint**: `GET /oauth/userinfo`
  - Returns user information based on the access token
  - Respects granted scopes

## Supported Grant Types

1. **Authorization Code Grant** (Recommended for web applications)
   - Most secure OAuth 2.0 flow
   - Supports PKCE for additional security

2. **Client Credentials Grant** (For service-to-service communication)
   - Machine-to-machine authentication
   - No user interaction required

3. **Refresh Token Grant**
   - Obtain new access tokens without user interaction
   - Enabled by default

## Scopes

The OAuth provider supports the following scopes:

- `openid`: makes the request an OpenID Connect request, so the app gets an ID token
- `profile` (default): Access to basic profile information (name, username)
- `email`: Access to email address and verification status. This is the primary address. When a superadmin sets email domains on the app, it is the user's confirmed address on one of those domains, and a user without one cannot use the app
- `basic_info`: the same claims as `profile` and `email`, in one scope (see "Scope registry")
- `phone`: the user's phone number (`phone_number`)
- `admin`: Administrative privileges (restricted)
- `slack`: Patchwork Labs Slack membership (`slack_member`, `slack_id`)
- `groups`: the user's groups that are linked to this app (`groups`)
- `roles`: the user's roles in this app (`roles`)
- `verification`: if the user passed identity verification, not the ID details (`verification_status`)
- `residency`: if the user lives in the US, and when Weave checked it (`us_resident`, `us_residency_checked_on`)
- `age`: the user's age group, not the birthday (`age_band`, see "Age band claim")
- `social`: the accounts the user linked on other sites (`social_profiles`, see "Social profile claims")
- `patches`: the user's roles for each patch (`patches`, see "Patch claims")
- `directory`: the directory API, for `client_credentials` tokens only (see "Directory API")
- `guardian`, `demographics`: one more directory field each, next to `directory` (see "Directory fields and scopes")
- `slack_lookup`: the Slack ID of a user who may not use the app, next to `directory` (see "Directory API")
- `fulfillment`: read a user's shipping address, for `client_credentials` tokens only (see "Shipping address API")
- `quilt`: the Quilt patch API, for `client_credentials` tokens only (see "Resource servers")
- `stash`: archive URLs in Stash, for `client_credentials` tokens only (see "Resource servers")
- `introspect`: introspect the `client_credentials` tokens of other apps (see "Resource servers")

`directory`, `guardian`, `demographics`, `slack_lookup`, `fulfillment`, `quilt`, `stash` and `introspect` are app scopes. A
user can't grant them: the authorization endpoint answers `invalid_scope` for
each one. Any admin can allow `directory`, `guardian`, `demographics`, `fulfillment`, `quilt` and `stash` on
an app. Only a superadmin can add or remove `introspect` and `slack_lookup`. An app gets an app
scope only when its scopes field lists it: an empty scopes field allows the
user scopes, not the app scopes.

### Trust levels

Each app has a trust level (`trust_level`):

- `internal`: an admin made it. Its scopes are up to the admin.
- `third_party`: a member made it. It can have only `openid`, `profile`,
  `email`, `basic_info`, `slack`, `groups` and `roles`. The model refuses every other scope
  and an empty scopes field, on every path that saves the app. Its redirect
  URIs must use https, http on `localhost`, or a scheme such as
  `com.example.app`. The consent page says that a member made the app.

The lists are in `app/services/oauth_app_scopes.rb`. A new scope is closed to
third-party apps until someone adds it there. Only a superadmin can change the
trust level of an app. A change to `third_party` revokes every token of the
app, because a token keeps the scopes it was issued with. Weave also refuses a
token of a third-party app that holds any other scope. An internal app can use
http on `localhost` too.

### Who can change which scopes

`Admin::OauthApplicationPolicy#allowed_scopes` gives the scopes that an editor can add
or remove: every scope for a superadmin, and every scope but `introspect` and
`slack_lookup` for an admin (`superadmin: true` in `lib/oauth_scope.rb`). The other scopes are locked. Each edit saves:

```
final = (submitted ∩ allowed) ∪ (existing − allowed)
```

So an editor can't add a locked scope, and can't remove one that the app has.
Weave saves the rest of the form and names the locked scopes in the notice. If
every submitted scope is refused, Weave does not save the form, because an
empty scopes field allows every user scope. A scope in
`OauthAppScopes::CONSOLE_ONLY` is valid, but no form can add or remove it.

The `profile` scope also includes `pronouns`, a non-standard claim (a free-text
string such as `they/them`). It is in the ID token and the userinfo response.
It is omitted when the user has not set pronouns.

### Scope registry

`lib/oauth_scope.rb` defines every scope: its title, description and icon, the
claims it gives, and the values the consent page shows. Doorkeeper, the ID
token, the userinfo response, the discovery documents, the consent page and the
scopes hint on the admin application forms all read it.

```mermaid
flowchart LR
  R[lib/oauth_scope.rb] --> D[Doorkeeper scopes]
  R --> C[ID token and userinfo claims]
  R --> P[Consent page: the user's own values]
  R --> A[Admin application forms]
  R --> F[Directory API fields]
```

A claim always belongs to a consent field, and the page shows the value of the
field's first claim. A field's other claims (for example `given_name` next to
`name`) say the same thing in another form and are not on the page. A claim that
says something new needs its own field.

A composite scope has `includes`: it stands for other scopes and gives their
claims. `basic_info` includes `profile` and `email`. When an app asks for a
composite scope and a scope it includes, the consent page shows each value one
time. An app's scopes field must list the composite scope by name: an app with
`profile email` can't ask for `basic_info`, and an app with only `basic_info`
can't ask for `email`. An app without `profile` in its scopes field must send
`scope` in the authorization request, because the default scope is `profile`.

To add a scope, add it to `OauthScope::ALL`, add it to the list above and
restart the server.

### Slack membership claims

Signing up for Weave does not make someone a full member of the Patchwork Labs
Slack. New users join Slack as single-channel guests and become full members
only after they accept the Code of Conduct. Request the `slack` scope to tell
the two apart:

| Claim | Type | Meaning |
|-------|------|---------|
| `slack_member` | boolean | `true` when the user is a regular (non-guest) member of the Slack workspace. |
| `slack_id` | string | The user's Slack user ID. Omitted until they join Slack. Guests have one too, so check `slack_member` before you invite it to a channel. |

Users with `slack_member: false` can still sign in. Each client decides what to
allow them to do. Send them to `https://slack.patchworklabs.org` to finish
joining.

```mermaid
stateDiagram-v2
    [*] --> pending: sign up
    pending --> pending: confirm email, Slack invite sent
    pending --> pending: accept invite (single-channel guest)
    pending --> member: accept Code of Conduct (promoted)
    member --> pending: made a guest or deactivated in Slack
    [*] --> member: imported from Slack as a full member
```

### Age band claim

Each patch sets its own age rules. For example, a patch can have a minimum age
of 13 and give priority to high school students. Request the `age` scope to
check these rules. Weave sends the age group, never the birthday.

| `age_band` | Meaning |
|------------|---------|
| `under_13` | The user is younger than 13. |
| `13_17` | The user is 13 to 17. |
| `18_plus` | The user is 18 or older. |

Rules:

- The claim is in the ID token and the userinfo response. The directory API sends it as a field only when the app's scopes list `age`.
- Weave calculates the value from the birthday on each request and does not store it. The value changes on the day the user turns 13 or 18. Do not keep an old value for a long time.
- Weave omits the claim when it does not know the birthday. Weave asks for a missing birthday at the next sign-in.
- Weave never sends `birthday`, `slack_birthday` or `acknowledged_over_13_at` to an app.
- Guardian consent for users under 18 is a different check. Weave does it for all apps (see `docs/GUARDIAN_CONSENT.md`).

```mermaid
flowchart LR
  B[(users.birthday)] --> W[Weave]
  W -- "age_band: 13_17" --> P[Patch app]
  P -. "never gets" .-> B
```

### Social profile claims

Members link accounts on other sites (GitHub for now) on
`/profile/social`. To link an account, the member signs in to the site, so a
linked account belongs to the member. Request the `social` scope to get them:

```json
"social_profiles": [
  { "provider": "github", "id": "583231", "username": "octocat" }
]
```

`id` is the site's account id. It does not change when the member changes
their username, so match on `id`. `username` is the username when the member
last linked or refreshed the account. A rename on the site does not reach
Weave until the member clicks "Refresh", so the old username can belong to
someone else by then. Do not use `username` to find the account. The list is empty when
the member linked no accounts. Each member can link one account of each site,
and each account can be linked to one member only.

When the `github_student_status` flag is on and a member links or refreshes a
GitHub account, Weave also asks GitHub Education if the account belongs to a
verified student. The member and Weave admins see the answer. The claim does
not include it. Without an answer the status is unknown. Keep the flag off for
now: GitHub answers 401 to our apps, probably because it must approve them.

```mermaid
sequenceDiagram
    participant M as Member
    participant W as Weave
    participant G as GitHub
    M->>W: POST /auth/github (Link GitHub)
    W->>G: Redirect to the GitHub sign-in
    G->>W: GET /auth/github/callback (code)
    W->>G: Exchange the code, read the public profile
    W->>G: Ask GitHub Education for the student status (flag on)
    W->>W: Save the account id, username and student status (not the token)
    W->>M: Email "A GitHub account was linked"
```

Weave reads the GitHub OAuth app from `GITHUB_CLIENT_ID` and
`GITHUB_CLIENT_SECRET`, or from `github.client_id` and `github.client_secret`
in the credentials file. Set the callback URL of the GitHub OAuth app to
`https://<host>/auth/github/callback`. Without both values, the profile page
does not offer GitHub.

## Using the OAuth Provider

### 1. Register an OAuth Application

Administrators can register OAuth applications through the admin interface:

1. Navigate to `/admin/oauth_applications`
2. Click "New OAuth Application"
3. Fill in the application details:
   - **Name**: Application name
   - **Redirect URI**: Callback URL(s) for your application
   - **Scopes**: Requested scopes (space-separated)
   - **Confidential**: Whether the client can keep secrets secure

#### Developer apps

A member can make their own apps on `/developer/apps`, with no admin approval.
They turn on developer mode there first (`users.developer_mode`).

- Every such app is `third_party` (see "Trust levels"). Its developers pick
  only `openid`, `profile` and `email`. An admin can add `slack`, `groups` and
  `roles`. A developer can't remove those, and a forged scope is dropped.
- The owner invites collaborators by email. The email holds no token: the
  invited person signs in, and Weave shows the invitation if they confirmed
  that address.
- Collaborators change the app, regenerate the secret, revoke all
  authorizations and read the activity log. Only the owner deletes the app and
  picks collaborators (`DeveloperAppPolicy`).
- When a superadmin makes the app internal, its developers can only look at it.
  They still have the client secret: regenerate it before you add scopes.
- When the owner deletes their account, the collaborator who has been on the
  app the longest, and whose account is active, becomes the owner. An app with
  no such collaborator is deleted.

```mermaid
stateDiagram-v2
    [*] --> pending: invite
    pending --> accepted: accept
    pending --> declined: decline
    pending --> cancelled: owner cancels
    accepted --> removed: owner removes, or the collaborator leaves
    declined --> pending: invite again
    cancelled --> pending: invite again
    removed --> pending: invite again
```

### 2. Authorization Code Flow Example

```
# Step 1: Redirect user to authorization endpoint
GET /oauth/authorize?
  client_id=YOUR_CLIENT_ID&
  redirect_uri=YOUR_REDIRECT_URI&
  response_type=code&
  scope=profile+email&
  state=RANDOM_STATE

# Step 2: User authorizes the application

# Step 3: Exchange authorization code for access token
POST /oauth/token
  grant_type=authorization_code&
  code=AUTHORIZATION_CODE&
  redirect_uri=YOUR_REDIRECT_URI&
  client_id=YOUR_CLIENT_ID&
  client_secret=YOUR_CLIENT_SECRET

# Response
{
  "access_token": "...",
  "token_type": "Bearer",
  "expires_in": 7200,
  "refresh_token": "...",
  "scope": "profile email"
}

# Step 4: Use access token to access resources
GET /oauth/userinfo
Authorization: Bearer ACCESS_TOKEN
```

### 3. Client Credentials Flow Example

```
POST /oauth/token
  grant_type=client_credentials&
  client_id=YOUR_CLIENT_ID&
  client_secret=YOUR_CLIENT_SECRET&
  scope=profile

# Response
{
  "access_token": "...",
  "token_type": "Bearer",
  "expires_in": 7200,
  "scope": "profile"
}
```

### 4. Using PKCE (Proof Key for Code Exchange)

For enhanced security, especially in public clients:

```
# Generate code verifier and challenge
code_verifier = BASE64URL(RANDOM(32))
code_challenge = BASE64URL(SHA256(code_verifier))

# Step 1: Authorization request with PKCE
GET /oauth/authorize?
  client_id=YOUR_CLIENT_ID&
  redirect_uri=YOUR_REDIRECT_URI&
  response_type=code&
  code_challenge=CODE_CHALLENGE&
  code_challenge_method=S256&
  scope=profile

# Step 2: Token request with code verifier
POST /oauth/token
  grant_type=authorization_code&
  code=AUTHORIZATION_CODE&
  redirect_uri=YOUR_REDIRECT_URI&
  client_id=YOUR_CLIENT_ID&
  code_verifier=CODE_VERIFIER
```

## Token Expiration

- **Access Tokens**: Expire after 2 hours
- **Refresh Tokens**: Can be used to obtain new access tokens without re-authorization

## Accounts that can no longer sign in

Locking, suspending or deactivating a user ends their access everywhere, not just in Weave:

- `/oauth/authorize` treats them as signed out, the same as every other Weave page. A browser session also has to be live (not signed out or expired) to count.
- All their access tokens (and with them, refresh tokens) and unredeemed authorization codes are revoked, for every client.
- As a backstop for changes that skip model callbacks, `/oauth/token` refuses to issue tokens for them (`invalid_grant`) and `/oauth/userinfo` answers `401` with `WWW-Authenticate: Bearer error="invalid_token"`.
- An app with a session revoker is told to end its own session too (see [SESSION_REVOKERS.md](SESSION_REVOKERS.md)).

Unlocking or reactivating the account doesn't bring old tokens back; the user signs in to each client again.

## Restricting an app to some users

Each application has an access policy:

- `everyone` (the default): every user who can sign in to Weave can use the app.
- `restricted`: only users with an access grant or a role in the app can use the app. A grant or a role assignment names a user or a group. Group members count only while their membership is not expired, and members of a group inside the group count too (see [GROUPS.md](GROUPS.md)). Only access groups can have a grant or a role, not teams.

There is no admin bypass. An admin needs a grant like any other user. Only a superadmin can change the policy or the grants, on the app page in `/admin/oauth_applications`.

Weave checks access at every endpoint that issues or accepts a user's token:

```mermaid
flowchart TD
  A[GET or POST /oauth/authorize] -->|no access| D[403 page: You don't have access]
  A -->|access| C[Consent screen]
  T[POST /oauth/token: code exchange or refresh] -->|no access| E[invalid_grant, new token revoked]
  U[GET /oauth/userinfo] -->|no access| F["401, WWW-Authenticate: Bearer error=invalid_token"]
  I[POST /oauth/introspect] -->|no access| G["200, {active: false}"]
```

- A user without access sees a Weave page. Weave does not redirect to the client with `error=access_denied`, because the client can't give access.
- `client_credentials` tokens have no user, so the policy does not apply to them.
- The admin user page shows, for each restricted app, whether the user has access and why.
- When a user loses access (a membership is removed or expires, a grant, role or role assignment is removed, or an app becomes restricted), `RevokeLostAppAccessJob` revokes their tokens and unredeemed codes for that app. The endpoints above refuse those tokens before the job runs, so the job is cleanup.
- Most apps keep their own session after sign-in, and revoked tokens do not end it. To end it, give the app a session revoker: see [SESSION_REVOKERS.md](SESSION_REVOKERS.md).

### Access requests

A member can ask for access to a restricted app. A superadmin turns this on for each app: on the app page, choose an access request group. The group must be a manual group that has access to the app through a grant or a role.

A superadmin gives people the "Manage members" permission on the group in `/admin/groups` (see [GROUPS.md](GROUPS.md#permissions)). These managers decide requests on `/groups/<slug>`, and add and remove members there. Approval adds the member to the group, so `AppAccess` stays the only place that decides access.

```mermaid
sequenceDiagram
  participant M as Member
  participant W as Weave
  participant G as Group manager
  M->>W: GET /oauth/authorize (no grant)
  W-->>M: 403 page with a "Request access" form
  M->>W: POST /access_requests (reason)
  W-->>G: Email: a request is waiting
  G->>W: PATCH /access_requests/:id/approve
  W->>W: Add the member to the group
  W-->>M: Email: you now have access
```

- A member asks only when the refusal is "no grant". A missing code of conduct, guardian consent or verification has its own step.
- A member has one pending request per app.
- A group with no managers sends the email to the superadmins. A superadmin can also decide any request.
- Nobody decides their own request. An admin who impersonates a manager can't decide or change members.
- Pundit policies decide who may do what: `AccessRequestPolicy`, `GroupPolicy` and `Group::MembershipPolicy`.
- Before a removal or a group delete, the confirm box lists what only that group gives: restricted apps, app roles and patch roles (`GroupRemovalImpact`). It counts, but does not name, the apps that the manager can't see. An admin also sees a lost Code of Conduct waiver.

### App launcher

The account page (`/profile`) lists the apps that have **Show in the app launcher** on and a launch URL. A member sees the apps they can use, with an Open button. They also see the apps they can ask for, with a Request access button, and their pending requests. Set the launcher fields on the app's edit page: launch URL, icon URL (https) and a short description.

### Group claims

Request the `groups` scope to get a `groups` claim in the ID token and the
userinfo response. The value is a list of group slugs, for example
`["engineering", "staff"]`. It holds only the user's groups that are linked to
this app by an access grant or a role assignment. A user counts as a member of a
group when they are in it or in a group inside it (see [GROUPS.md](GROUPS.md)).
Weave never sends the full list of groups. An admin can
link a group to an app that is open to everyone, to send the claim without
limiting access. The list is empty when no linked group matches. Slugs never
change after a group is created, so clients can compare them safely.

An app can get its own names for its groups in place of the slugs, for example
`["designers", "employees"]`. An owner of the app sets the names on
`/apps/<id>/access` and turns them on there. It is all or nothing: every linked
group must have a name first, and a new link needs one. The directory API uses
the same names, in `groups` and in `?group=`. Change the app first, because the
claim changes at the next sign-in or userinfo call.

### Patch claims

A patch is a grant program of Patchwork Labs, for example Project Ganymede.
Weave keeps the patches in `/admin/patches`. Each patch has a slug, such as
`ganymede`, that never changes. It is the same slug as in Quilt. A person can
hold roles for a patch:

| Key | Where it comes from | Who gives it |
|---|---|---|
| `lead` | the `patch_lead` governance role, scoped to the patch slug | an owner proposes, a board member approves (see `docs/KYC.md` "Roles") |
| any other key, for example `quilt:viewer` or `reviewer` | a role that the patch defines (`PatchRole`) | a superadmin, in the "Roles" panel on the patch page (`/admin/patches/:slug`), to a user or a manual group |

A superadmin defines the roles of each patch, the same way as app roles (see
"App roles"). A role key never changes after the role is created, and the key
`lead` is reserved. A person holds a patch role directly or through an
unexpired group membership. An app reads the keys it knows and ignores the
rest, so a new role on a patch never breaks an app.

The claim does not open an app. When an app is restricted, add the
`patch-leads` system group to the app's access list to let every patch lead
sign in. Weave keeps that group in line with the `patch_lead` role: a lead
joins it when the role is granted, for a program in the Knot settings, and
leaves it when the last one is revoked. The app then reads the `patches` claim
to show each lead only their own patches.

Use the access list, not an app role. An app role on `patch-leads` also opens
the app, but it gives that role to every lead. For Quilt, the `viewer` app
role on this group would let each lead read every patch.

After the deploy that adds the group, run `bin/rails groups:sync_system` once.
Until then, or until the hourly sync, the group does not exist and existing
leads are not in it.

Give a role that is meant for one app that app's prefix, so another app never
reads it by mistake. Quilt reads only `lead` and `quilt:viewer`: a bare
`viewer` that a patch app uses does not open the patch's finances in Quilt.

Who changes what:

- Only a superadmin creates, renames and deletes a patch role, and gives one to a user or a group.
- Any admin removes an assignment, so access is quick to take away.
- Only a manual group can hold a patch role. A system group (`everyone`, `staff`, `admins` and the others) follows user attributes, so Weave refuses it.
- When a group holds a patch role, only a superadmin adds a member to it. A group manager and an approved access request can't.

Request the `patches` scope to get a `patches` claim in the ID token and the
userinfo response. The value is a JSON object. Each key is a patch slug, and
each value is the sorted list of the role keys that the user holds for that
patch, each key once:

```json
"patches": {"europa": ["reviewer"], "ganymede": ["lead", "quilt:viewer", "reviewer"]}
```

Rules:

- The object is empty (`{}`) when the user holds no patch role.
- Only active roles count. A revoked lead, a removed assignment, a deleted role and an expired group membership are left out at once, at the next token or userinfo call.
- Only patches that exist in Weave are listed.
- The keys are sorted. A slug never changes, so clients can compare it safely.
- The app's scopes field must list `patches`. An app with an empty scopes field gets `{}`.
- A patch role does not open an app whose access policy is restricted. Give the person an access grant too, or keep the app open to everyone and let it refuse people with no role.
- An app reads the claim at sign-in. A removed role stays in the app's session until the person signs in again. Check the directory API again before an action that matters.
- `PatchRoles` (`app/services/patch_roles.rb`) builds the value. Quilt depends on this shape. Do not change it without a change in Quilt.

The directory API sends the same object as `patches` when the app's scopes
list `patches` (see "Directory API").

```mermaid
flowchart LR
  P[(patches: ganymede)] --> UR[user_roles: patch_lead, scope ganymede]
  P --> R[patch_roles: quilt:viewer]
  U[User] -->|direct| A[patch_role_assignments]
  U -->|member| G[Group] -->|assignee| A
  A --> R
  UR -->|lead| PR[PatchRoles]
  R -->|quilt:viewer| PR
  PR --> C["patches claim: {ganymede: [lead, quilt:viewer]}"]
  PR --> D[Directory API: patches]
```

### Moving app roles to a patch

An app that kept its patch roles as app roles (see "App roles") can move them
to a patch. For example, Krater's app roles `reviewer` and `admin` become the
Ganymede patch roles `krater:reviewer` and `krater:admin`. `PatchRoleImport`
does the work, and a rake task runs it:

```bash
bin/rails patches:import_app_roles APP=<app public id or client id> PATCH=ganymede PREFIX=krater \
  ACTOR=<superadmin email>
```

- The app must belong to the patch. A superadmin sets the Patch field on the app's edit page first. The plan starts with the app name, its client id and the patch.
- Each app role becomes the patch role `<PREFIX>:<key>`, with the same name and description.
- Each user who holds the app role gets the patch role. A manual group that holds it gets the patch role too. A system group is skipped and reported: it can't hold a patch role.
- `ACTOR` must be a superadmin. Weave records them as the creator and in the change history.
- The task never changes the app roles or their assignments.
- It prints a warning with each group that holds a patch role. After the move, only a superadmin can add members to those groups.
- Without `APPLY=1` it is a dry run: it builds and checks every record, prints the plan and writes nothing. With `APPLY=1` it writes the plan in one transaction.

Each line of the plan has a status:

| Status | Meaning |
|---|---|
| `create` | Weave creates the role or the assignment. |
| `grant` | A `GROUP_MAP` group gets the role with no app role assignment for it. The line gives the group's active member count. |
| `present` | The role or the assignment already exists. |
| `conflict` | A patch role with the same key has another name or description. `APPLY=1` refuses. With `MERGE=1`, Weave keeps the patch role as it is and adds the assignments. |
| `previously removed` | An admin removed this assignment before. Weave skips it. With `RESTORE=1`, Weave gives it back. |
| `skip` | A system group. It can't hold a patch role. |
| `invalid` | The record does not pass its checks. `APPLY=1` refuses. |

A second run creates nothing: each item is `present`, or `previously removed`
when an admin took it away after the first run.

Use `GROUP_MAP=<slug>:<role key>,...` only when the app gives a role to the
members of a group by itself, outside Weave's app roles (a group fallback
that the app reads from the `groups` claim). Then each pair gives that
group the patch role of that app role key. Krater does this for
`krater-reviewers` and `krater-admins`: add
`GROUP_MAP=krater-reviewers:reviewer,krater-admins:admin` only if Krater
still reads those groups for the role.

The switch order:

1. Run the task without `APPLY=1`, and read the plan.
2. Run it again with `APPLY=1`.
3. Add `patches` to the app's scopes, and switch the app to read the `patches` claim (or the directory field).
4. Switch every list of people by role to the patch role filter of the directory API (`?patch=<slug>&patch_role=<key>`, see "Directory API"). The old `?role=<key>` filter gives `404` once the app role is gone.
5. If the app is restricted, give the holders an access grant (a user or a group). A patch role does not open a restricted app.
6. When no running copy of the app reads its app roles, remove the app roles in the app's "Roles" panel.

### App roles

An app can define its own roles, for example `member`, `reviewer` and `admin`.
A superadmin adds roles in the "Roles" panel on the app page, and gives each
role to users or groups. A role key never changes after the role is created.

Request the `roles` scope to get a `roles` claim in the ID token and the
userinfo response. The value is the sorted list of the app's role keys that the
user holds, directly or through an unexpired group membership, for example
`["admin", "reviewer"]`. The list is empty when the user holds no role.

A role also gives access to a restricted app, so an app that gives every user
a role does not need separate access grants. Prefer `roles` over `groups` to
make decisions in the app: the app owns its role keys, and group slugs belong
to Weave.

```mermaid
flowchart LR
  U[User] -->|direct| RA[Role assignment]
  U -->|member| G[Group] -->|assignee| RA
  RA --> R[App role: reviewer] --> C["roles claim: [reviewer]"]
  RA -->|restricted app| A[Access]
```

### Directory API

An app can check a user again without a browser session, for example before a
state change or when someone clicks a button in Slack. It calls the directory
API with its own `client_credentials` token.

To turn it on for an app, add `directory` to the app's scopes in
`/admin/oauth_applications`. Then request a token:

```bash
curl -u "$CLIENT_ID:$CLIENT_SECRET" -d grant_type=client_credentials -d scope=directory \
  https://weave.patchworklabs.org/oauth/token
```

| Request | Result |
|---|---|
| `GET /api/v1/directory/users/:sub` | One user |
| `GET /api/v1/directory/users?role=<key>` | `{"users": [...]}`: users who hold this app role |
| `GET /api/v1/directory/users?patch=<slug>&patch_role=<key>` | `{"users": [...]}`: users who hold this role of the app's patch. `patch_role=lead` lists the patch leads |
| `GET /api/v1/directory/users?group=<slug>` | `{"users": [...]}`: members of a group linked to this app |

An app with every scope in "Directory fields and scopes" gets this record (`patches`
is left out here):

```json
{
  "sub": "PWL1A2B3C4D5E",
  "name": "Ada Lovelace",
  "email": "ada@example.com",
  "email_verified": true,
  "slack_id": "U0123ABCD",
  "slack_member": true,
  "slack_required": true,
  "code_of_conduct_required": true,
  "groups": ["krater-reviewers"],
  "roles": ["reviewer"],
  "active": true,
  "minor": false,
  "guardian_verified": false,
  "verification_status": "verified",
  "us_resident": true,
  "us_residency_checked_on": "2026-10-01",
  "demographics_answered": true,
  "age_band": "18_plus"
}
```

Rules:

- `sub` is the Patchwork Labs ID. Use it as the key for users. Do not use `slack_id` or `email` as the key.
- The answer can have a different `sub` from the one you asked for. Then the old account was merged into this one: move your record to the new `sub` (see [ACCOUNT_MERGES.md](ACCOUNT_MERGES.md)).
- A user that the app may not serve (see "Restricting an app to some users") gives `404`, the same as an unknown `sub`.
- Exception: when the app's scopes also list `slack_lookup`, `GET /api/v1/directory/users/:sub` answers for such a user with only `{"sub": "...", "slack_id": "..."}`. A user with no Slack ID still gives `404`, and the lists still leave these users out. The other fields are missing, so read a missing `active` as "may not use this app". This is for Selvage, whose moderators also look up people who did not accept the code of conduct or are under the minimum age. Request the token with `scope=directory` as usual.
- `groups` and `roles` hold only the groups and roles linked to the calling app.
- `active` is `false` when the user can no longer sign in.
- `slack_required` is `false` when the user is in a sponsored project's group that waives the Patchwork Slack. If your app asks for `slack_member`, skip that check when `slack_required` is `false`.
- `code_of_conduct_required` is `false` when such a group waives the code of conduct, or an admin exempted the user. An exempt user can still be a Slack guest: Weave promotes guests only when they accept the code of conduct, so a Slack admin promotes them by hand.
- `minor` is `true` when the user is under 18, from their birthday. It is `false` when Weave does not know the birthday yet. Weave asks for a missing birthday at the next sign-in. Only the directory sends this field. It is not a claim.
- `guardian_verified` is `true` for a minor whose guardian was checked beyond the email link: a Weave admin recorded a signed form and a call or video check, or the minor passed identity verification with the guardian on the call (a pass needs a granted consent). The email consent alone does not set it. A revoked consent or a pass that no longer stands ends it. Ask for it before your app gives a minor money or other risk. It is `false` for adults.
- A field can be missing because the app's scopes do not allow it (see "Directory fields and scopes").
- `age_band` is in the response only when the app's scopes list `age` and Weave knows the birthday (see "Age band claim").
- `patches` is in the response only when the app's scopes list `patches` (see "Patch claims").
- `demographics_answered` is `true` when the user saved answers to the demographics form. Weave never sends the answers. Ask for it before a user's first grant application. To send the user to the form, link to `/profile/demographics?return_to=<url>`. After a save, Weave sends the user back to `return_to` when its origin matches a redirect URI of an internal app. Weave ignores any other `return_to`.
- `?group=` works only for a group linked to the app. `?role=` works only for a role of the app. Other values give `404`.
- Pass exactly one of `role`, `group` and `patch`, or the API answers `400`. `patch` needs `patch_role`, and `patch_role` needs `patch`.
- `?patch=&patch_role=` needs `patches` in the app's scopes, or the API answers `403` with `insufficient_scope`. It works only for the patch the app belongs to (the Patch field on the app's edit page). Another patch, an app with no patch and an unknown role key give `404`, like `?role=`.
- `?patch=&patch_role=<key>` lists the users who hold the patch role directly or through an unexpired group membership. `patch_role=lead` lists the users with an active patch lead role for the patch. Like the other lists, it leaves out users the app may not serve, and each user has the `patches` field.
- A token with a user, a token without the `directory` scope, or a token of an app whose scopes do not list `directory` gives `403`.

#### Directory fields and scopes

Each field of a user belongs to a scope. The API reads the scopes that the app's
scopes field lists, not the scopes of the token. A field that the app may not
have is left out of the answer. It is not `null`.

| The app's scopes list | Fields |
|---|---|
| `directory` | `sub`, `active` |
| `profile` | `name` |
| `email` | `email`, `email_verified` |
| `slack` | `slack_id`, `slack_member`, `slack_required`, `code_of_conduct_required` |
| `groups` | `groups` |
| `roles` | `roles` |
| `verification` | `verification_status` |
| `residency` | `us_resident`, `us_residency_checked_on` |
| `age` | `age_band`, `minor` |
| `patches` | `patches` |
| `guardian` | `guardian_verified` |
| `demographics` | `demographics_answered` |
| `slack_lookup` | `slack_id` |

`basic_info` gives the fields of `profile` and `email`. The table comes from
`directory:` in `lib/oauth_scope.rb`. `guardian` and `demographics` are app
scopes, because their fields are not claims. Request the token with
`scope=directory` as usual.

The `directory_field_scopes` flag turns this rule on. While it is off, only
`age_band` and `patches` need their scope, and every app with `directory` gets
the other fields.

**Add the scopes before you turn on the flag.** A missing field looks like a
normal answer, so an app can do the wrong thing without an error. Turning the
flag off does not undo what an app did with the missing field.

1. Deploy Weave. The `guardian` and `demographics` scopes do not exist before.
2. Run `bin/rails oauth:directory_fields`. It lists every app that has
   `directory`, and the fields that each one loses. It changes nothing.
3. Add the missing scopes to each app in `/admin/oauth_applications`. Keep the
   scopes that the app has. These are the scopes for the fields that each app
   uses:

   | App | Scopes for the directory |
   |---|---|
   | Krater | `directory profile email slack groups roles patches age verification residency demographics` |
   | Quilt | `directory profile slack roles` |
   | Selvage | `directory profile email slack` |
   | Stash | `directory profile email roles` |

   Check the code of every other app that the task lists. Update the
   setup guide of each app too, so that a new registration has the same scopes.
4. Run the task again. Each field that an app still loses must be one that the
   app does not use. Then turn on the flag for everyone at `/admin/flipper`.

A scope in the app's scopes field does not change what the app gets at sign-in.
The app gets a claim only when it asks for the scope and the user agrees.

### Shipping address API

A patch app that ships hardware or other things to members reads the shipping
address from Weave when it ships. Weave keeps the only copy.

**Do not store the address.** Read it, print the label, and discard it. Read
it again for the next shipment. Do not write it to your database, your logs,
a cache, or a spreadsheet. A carrier or a fulfillment service can keep it only
as long as the shipment needs it. When a member changes or deletes the address
in Weave, the next read gets the change.

To turn it on for an app, add `fulfillment` to the app's scopes in
`/admin/oauth_applications`. Then request a token:

```bash
curl -u "$CLIENT_ID:$CLIENT_SECRET" -d grant_type=client_credentials -d scope=fulfillment \
  https://weave.patchworklabs.org/oauth/token
```

```mermaid
sequenceDiagram
  participant P as Patch app
  participant W as Weave
  P->>W: POST /oauth/token (client_credentials, scope=fulfillment)
  W-->>P: access_token
  P->>W: GET /api/v1/directory/users/:sub/shipping_address
  W->>W: AppAccess.permitted? and write audit row
  W-->>P: address (Cache-Control: no-store)
  P->>P: print the label, do not save the address
```

`GET /api/v1/directory/users/:sub/shipping_address` gives the fields that a
label needs:

```json
{
  "sub": "PWL1A2B3C4D5E",
  "name": "Ada Lovelace",
  "phone": "+15555550123",
  "id": "addr_...",
  "line1": "1 Main St",
  "line2": "Apt 2",
  "line3": null,
  "city": "Boston",
  "state": "MA",
  "postal_code": "02115",
  "country": "US"
}
```

Rules:

- `name` is the contact name on the address. When the address has no contact name, it is the user's first and last name. It is `null` when Weave has neither.
- `phone` is the contact phone number in E.164 format, or `null`. Carriers ask for it on most international labels.
- `country` is the ISO 3166-1 alpha-2 code.
- An unknown `sub`, a user that the app may not serve, and a user with no complete shipping address all give `404`.
- A token with a user, a token without the `fulfillment` scope, or a token of an app whose scopes do not list `fulfillment` gives `403`. The `directory` scope is not enough.
- Each read that gives an address writes an audit row with the app, the `sub`, the IP and the time. Admins see the reads on the user's page in `/admin/users`.
- The response has `Cache-Control: no-store`.
- The endpoint allows 30 requests per minute for each IP, and 30 for each token.

### Resource servers

A resource server is an app that other apps call with their own Weave token.
Quilt, the funding service, is one: Krater calls Quilt's patch API with a
`client_credentials` token that has the `quilt` scope. Stash, the archive, is
another: a patch app archives a URL in Stash with a token that has the `stash`
scope. Weave tokens are opaque, so the resource server checks each token at the
introspection endpoint.

An app may introspect its own tokens. To introspect the tokens of other apps,
the resource server's app must be allowed the `introspect` scope. Even then,
Weave shows it only tokens that have no user (`client_credentials` tokens). It
gets `{"active": false}` for a user's token of another app.

Setup, in `/admin/oauth_applications`:

1. A superadmin adds `introspect` to the scopes of the resource server's app (Quilt, Stash).
2. An admin adds the resource server's scope (`quilt`, `stash`) to each app that calls it (Krater).

```mermaid
sequenceDiagram
  participant K as Krater
  participant W as Weave
  participant Q as Quilt
  K->>W: POST /oauth/token (client_credentials, scope=quilt)
  W-->>K: access_token
  K->>Q: request with Authorization: Bearer access_token
  Q->>W: POST /oauth/introspect (Basic auth with Quilt's client ID and secret)
  W-->>Q: {"active": true, "client_id": "<Krater uid>", "scope": "quilt", ...}
  Q-->>K: response
```

The resource server sends the token with its own client credentials:

```bash
curl -u "$QUILT_CLIENT_ID:$QUILT_CLIENT_SECRET" -d token="$TOKEN" \
  https://weave.patchworklabs.org/oauth/introspect
```

```json
{
  "active": true,
  "client_id": "Krater's client ID",
  "scope": "quilt",
  "token_type": "Bearer",
  "exp": 1791234567,
  "iat": 1791227367
}
```

Rules for the resource server:

- Refuse the request unless `active` is `true`. An inactive, revoked, expired, unknown or hidden token gives only `{"active": false}`.
- Refuse the request unless `scope` (a space-separated list) includes the resource server's own scope (`quilt` for Quilt, `stash` for Stash).
- Use `client_id` to find the calling app. When a superadmin linked the calling app to a patch (the Patch field on the app's edit page), the response also has `patch`: the patch slug, for example `"patch": "ganymede"`. Weave sends `patch` only for a token with no user. It is not in the response when the app has no patch.
- Keep a result for up to 60 seconds, keyed by a hash of the token, and never past `exp`. A revoked token can then work for up to 60 seconds.
- Authenticate with HTTP Basic. A bearer token can introspect only tokens of its own app.

## Security Considerations

1. **HTTPS Required**: OAuth endpoints enforce HTTPS in production
2. **State Parameter**: Always use the state parameter to prevent CSRF attacks
3. **PKCE**: Recommended for all public clients
4. **Confidential Clients**: Store client secrets securely
5. **Token Storage**: Store tokens securely on the client side
6. **Scope Limitation**: Request only necessary scopes

## Admin Management

OAuth applications can be managed through the admin interface at `/admin/oauth_applications`:

- View all registered applications
- Create new applications
- Edit application details
- Regenerate client secrets
- Delete applications
- View application access tokens

## API Integration

For programmatic access, use the API endpoints with service key authentication or OAuth tokens:

```
# Using OAuth token
GET /api/v1/users/me
Authorization: Bearer YOUR_ACCESS_TOKEN

# Using service key (for service-to-service)
POST /api/v1/auth/authenticate
X-Service-Key: YOUR_SERVICE_KEY
```

## Troubleshooting

### Common Issues

1. **Invalid redirect_uri**: Ensure the redirect URI matches exactly what was registered
2. **Invalid client credentials**: Check client_id and client_secret
3. **Token expired**: Use refresh token to obtain a new access token
4. **Insufficient scope**: Request appropriate scopes during authorization

### Testing

You can test the OAuth flow using tools like:
- [OAuth 2.0 Playground](https://www.oauth.com/playground/)
- Postman
- cURL

Example cURL request:
```bash
curl -X POST https://your-idp-domain.com/oauth/token \
  -d "grant_type=client_credentials" \
  -d "client_id=YOUR_CLIENT_ID" \
  -d "client_secret=YOUR_CLIENT_SECRET" \
  -d "scope=profile"
```

## Further Reading

- [OAuth 2.0 RFC 6749](https://datatracker.ietf.org/doc/html/rfc6749)
- [OAuth 2.0 Server Metadata RFC 8414](https://datatracker.ietf.org/doc/html/rfc8414)
- [PKCE RFC 7636](https://datatracker.ietf.org/doc/html/rfc7636)
- [Doorkeeper Documentation](https://doorkeeper.gitbook.io/guides/)
