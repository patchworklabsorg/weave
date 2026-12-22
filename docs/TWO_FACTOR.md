# Two-factor sign-in

A member can add an authenticator app (TOTP) at `/profile/two_factor`. From then on, an email link or a password is not enough to sign in: Weave also asks for a code from the app, or a backup code. A passkey needs the device and its PIN, fingerprint or face, so it counts as two factors and signs in alone (see [PASSKEYS.md](PASSKEYS.md)).

## Who must have it

Two-factor sign-in is optional for members. It is required (`User#two_factor_required?`) for:

- every admin, superadmin and owner
- every verifier, identity lead, key holder, board member and patch lead (`User::TWO_FACTOR_ROLES`). The staff and contractor roles alone do not need it, because in Weave they give no access to other people's data. Managers of a group do not need it either, although they can add people to their group.

An app or a passkey is enough. Someone who must have two-factor sign-in and has neither can still sign in with one factor, but every page sends them to `/profile/two_factor` until they add one. This covers `/admin` and its engines (`AdminConstraint`), OAuth sign-in to other apps (`config/initializers/doorkeeper.rb`) and all other signed-in pages (`ApplicationController#authenticate_user!`). After the setup they go back to the page they asked for.

For these accounts:

- A passkey also turns the second step on: an email link or a password then needs the passkey or a backup code. For other members a passkey does not change the email link.
- The first passkey makes the first backup codes. An account that already had a passkey when it got the role makes them on `/profile/two_factor`.
- Weave refuses to remove the last app or passkey.
- Apps that the person signed in to before the setup keep their tokens. The rule applies at the next authorization.

## Sign-in

Every sign-in is a `LoginAttempt`. It collects verified factors and makes the `user_sessions` row once, when they are enough.

```mermaid
sequenceDiagram
    participant B as Browser
    participant W as Weave
    B->>W: first factor (email link or password)
    W->>W: LoginAttempt.start!
    alt no second factor needed
        W-->>B: session
    else app on, or a required account with a passkey
        W-->>B: cookie + redirect to /login/attempts/:id
        B->>W: code from the app, a backup code, or a passkey
        W-->>B: session + redirect (root, or the pending /oauth/authorize)
    end
```

| Factor | Counts as |
| --- | --- |
| `email`, `password` | the first factor |
| `totp`, `backup_code` | the second factor |
| `passkey` | both |

An email link and a password together are still one factor.

## Rules

- An attempt lasts 15 minutes and belongs to the browser that verified the first factor (a signed, HTTP-only cookie). It does not start when the link is asked for, because people open the link in another browser.
- A code from the app works once, and for 15 seconds before and after its 30-second step.
- After 5 wrong codes for one user, Weave refuses codes for that user for 15 minutes, in every attempt (`TwoFactor`, `AttemptLimiter`). `Rack::Attack` also allows 10 posts a minute for each attempt.
- `user_sessions.second_factor_at` records that a session had two factors. `SessionAuthenticator` refuses a session without it when the account needs a second factor, so the setup also signs other one-factor sessions out.
- The session gets a new id when it gets its second factor from a setup, so a copy of the old cookie does not work.
- The secret is encrypted with Lockbox. Backup codes are bcrypt digests. Neither goes to PaperTrail, the takeout or the logs.
- To add an app, the member confirms who they are first ([STEP_UP.md](STEP_UP.md)). The app and the backup codes can then confirm other sensitive actions.
- To turn the app off or make new backup codes, the member enters a current code. Someone with only a passkey has no code, so new backup codes do not ask for one.
- New backup codes work only after the member confirms that they saved them. The old ones work until then.
- The member gets an email on every change, and each time a backup code is used.
- An admin cannot change these settings while impersonating a member.

## A member who lost everything

An account that needs a second factor, and has lost its app, backup codes and passkeys, cannot sign in. Check who they are on a call. Then, in the audited production console (see [CONSOLE_ACCESS.md](CONSOLE_ACCESS.md)):

```ruby
TwoFactor.reset!(User.find_by(p_id: "PWL..."))
```

This removes the app, the backup codes and every passkey, and signs the account out everywhere. The member gets an email, and signs in with an email link again. An admin must then set two-factor sign-in up again.

The console itself needs an admin with two factors to sign it in at `/admin/console_access`. Keep at least two admins set up, so that one can reset the other. If no admin can sign in, a person with a shell on the host runs the same call through `bin/rails runner`, which is not audited, and writes down what they did and why:

```bash
docker exec weave-web bin/rails runner 'TwoFactor.reset!(User.find_by!(p_id: "PWL..."))'
```
