# Two-factor sign-in

A member can add an authenticator app (TOTP) at `/profile/two_factor`. From then on, an email link or a password is not enough to sign in: Weave also asks for a code from the app, or a backup code. A passkey needs the device and its PIN, fingerprint or face, so it counts as two factors and signs in alone (see [PASSKEYS.md](PASSKEYS.md)).

## Sign-in

Every sign-in is a `LoginAttempt`. It collects verified factors and makes the `user_sessions` row once, when they are enough.

```mermaid
sequenceDiagram
    participant B as Browser
    participant W as Weave
    B->>W: first factor (email link or password)
    W->>W: LoginAttempt.start!
    alt no authenticator app
        W-->>B: session
    else app on
        W-->>B: cookie + redirect to /login/attempts/:id
        B->>W: code from the app, or a backup code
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
- `user_sessions.second_factor_at` records that a session had two factors. `SessionAuthenticator` refuses a session without it when the account has an app, so the setup also signs other one-factor sessions out.
- The secret is encrypted with Lockbox. Backup codes are bcrypt digests. Neither goes to PaperTrail, the takeout or the logs.
- To add an app, the member confirms who they are first ([STEP_UP.md](STEP_UP.md)). The app and the backup codes can then confirm other sensitive actions.
- To turn the app off or make new backup codes, the member enters a current code.
- New backup codes work only after the member confirms that they saved them. The old ones work until then.
- The member gets an email on every change, and each time a backup code is used.
- An admin cannot change these settings while impersonating a member.

## A member who lost everything

A member with no app, no backup code and no passkey cannot sign in. Check who they are on a call. Then, in the audited production console (see [CONSOLE_ACCESS.md](CONSOLE_ACCESS.md)):

```ruby
TwoFactor.turn_off!(User.find_by(p_id: "PWL..."))
```

The member gets an email, and signs in with an email link again.
