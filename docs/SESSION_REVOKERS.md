# Session revokers

Most apps keep their own session after a member signs in with Weave. When the member loses access to the app, Weave revokes its own tokens, but that session goes on. A session revoker is an address in the app that Weave calls, so that the app can end the session.

An app without a revoker gets no calls. Its sessions run out on their own.

## Flow

```mermaid
sequenceDiagram
  participant Trigger as Change or 5-minute sweep
  participant Check as AppSessionCheck
  participant Job as CallRevokerJob
  participant App

  Trigger->>Check: this member, this app, or everyone
  Check->>Check: open app sign-ins, access is gone?
  Check->>Job: RevokerCall (pending)
  Job->>Job: access is still gone?
  Job->>App: POST
  alt 2xx
    Job->>Job: call delivered, sign-in ended
  else other status, timeout or blocked URL
    Job->>Job: try again with a growing wait (10 attempts, about 4 hours)
  end
```

- **Who gets a call.** `AppSignIn` holds one row for each member and app. Weave writes it when it issues a token to a member. Weave calls an app only about a member who signed in to it.
- **When.** `RevokeLostAppAccessJob` runs the check a few seconds after a change: a membership, grant or role is removed, an app gets a stricter rule, or an account is locked. `SweepAppSignInsJob` checks everyone every 5 minutes. It finds a loss of access that no change announces, such as a membership that expires.
- **The rule.** `AppAccess.usable?`: the account can sign in, and `AppAccess.permitted?` is true.
- **A deleted account.** The call is queued before the account goes, with its own copy of the member's ID. If all attempts fail, Weave can't start again, because the account is gone.
- **An app that is down.** Weave sends one call at a time to each app, so one slow app does not hold up other jobs.
- **Failed calls.** After the last attempt the call is `failed`, and the sign-in stays open. The sweep starts a new call after 6 hours, or at once after an admin changes the revoker. Weave never turns a revoker off by itself.
- **Access comes back.** Weave cancels a call that is still waiting.

## Set up a revoker

Any admin can see the revoker and its call log on the app's page in **Admin > OAuth applications**. Only a superadmin can change it.

1. Turn on the `session_revokers` flag at `/admin/flipper`. While it is off, Weave sends no calls for any app, and calls that already wait stay on hold. They go out in the 3 hours after it is on again.
2. On the app's page, in **Session revoker**, click **Set up**. Choose the type, enter the URL and save. Use Back-Channel Logout when the app's OpenID library supports it. Use the webhook for any other app.
3. For a webhook, copy the signing secret and give it to the app. Weave stores it encrypted and shows it only once. A new URL gets a new secret, and **Rotate** makes a new one at any time.
4. Sign in to the app, then click **Send test**. The app gets a real call for your own account, with the reason `test`. Your session in the app must end.

The URL rules are the same as for webhooks: see "URL rules (SSRF guard)" in [WEBHOOKS.md](WEBHOOKS.md).

## Build the receiver

1. Check the signature. Refuse the request if it is wrong.
2. End every session of the member that `sub` names. `sub` is the same value as in the ID token.
3. Answer with a `2xx` status in 10 seconds or less, also when the member has no session. Any other answer makes Weave try again.

A call can arrive more than once. To end a session that already ended is a success.

Also keep your own sessions short. A call can fail for hours if your app is down.

### Back-Channel Logout

[OpenID Connect Back-Channel Logout 1.0](https://openid.net/specs/openid-connect-backchannel-1_0.html). Weave sends a form-encoded `POST` with one field, `logout_token`. It is a JWT that Weave signs with the same key as the ID tokens, so there is no secret to share. The discovery document says `backchannel_logout_supported: true` while the flag is on.

Check the token as the specification says (section 2.6): the signature with the keys at `/oauth/discovery/keys`, `iss`, `aud` (your client ID), `exp`, and the logout event in `events`.

- There is no `sid`. End every session of the `sub`.
- The token is valid for 2 minutes.
- Each attempt has its own `jti`. You can refuse one that you saw before.
- The header has `typ: logout+jwt`. The token holds no reason and no email address.

### Webhook

A JSON `POST` with the same headers and signature as the service webhooks. "Verify the signature" in [WEBHOOKS.md](WEBHOOKS.md) shows how to check it, with the revoker's secret as the key.

```json
{
  "id": "rvkcall_...",
  "type": "app_access.revoked",
  "created_at": "2026-12-21T17:05:00.000Z",
  "data": {
    "sub": "PWL1ABCDEF012",
    "email": "ada@example.com",
    "client_id": "...",
    "reason": "access_removed"
  }
}
```

| Field | Value |
| --- | --- |
| `id` | The ID of the call. It is the same on each retry. |
| `sub` | The member's Weave ID, as the app got it at the last sign-in. A session from an earlier sign-in can still have an old Weave ID, if an admin changed the ID in between. |
| `email` | The member's email address, or `null`. Weave sends it only to an app that got the `email` scope. It is also `null` when an app with email domains loses a member because the address on that domain was removed. Match on `sub`, because an address can change. |
| `client_id` | The app's OAuth client ID. |
| `reason` | `access_removed`, `account_inactive` (locked, suspended or deactivated), `account_deleted` or `test`. |

`access_removed` does not say why. The cause can be private, such as the member's age or an identity check.

## Data

`RevokerCall` keeps the status, the number of attempts and the last answer for 30 days. The member's ID and email are cleared from the row when the call is done. `AppSignIn` rows are in the member's export and go with the account.
