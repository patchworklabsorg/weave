# Step-up

A sensitive action needs fresh proof of who the person is, not only a live session. The person confirms at `/step_up` and goes back to the page they came from. The proof is on their `user_sessions` row (`last_step_up_at`, `last_step_up_action`). It is good for 15 minutes and for one action.

## Actions

`StepUp::ACTIONS` is the list.

| Action | Where | Emailed code when the member has a passkey |
| --- | --- | --- |
| `add_passkey` | `PasskeysController#options`, `#create` | No |
| `remove_passkey` | `PasskeysController#destroy` | No |
| `add_totp` | `TotpsController#create`, `#show`, `#update` | No |
| `new_backup_codes` | `BackupCodesController#create`, only for an account with a passkey and no app | No |
| `email_change` | `EmailAddressesController#create`, `#make_primary`, `#destroy` | No |
| `oidc_reauth` | `prompt=login` and `max_age` at `/oauth/authorize` | Yes |

An admin changes their own email on their profile too: the admin panel does not take it.

Changing the primary address also needs links in both inboxes ([EMAIL_CHANGE.md](EMAIL_CHANGE.md)).

Removing a passkey, making backup codes and changing or removing an address use the proof up. The next one needs a new proof.

## Methods

- **Passkey**: always, when the member has one that works. User verification is required.
- **Emailed code**: eight digits, to the primary address. It works once, for 10 minutes, in the session and for the action it was asked for. It stops after five tries. A new code can be sent each minute. Weave stores only a keyed hash, and the mail job holds the code encrypted.

- **Code from the authenticator app, or a backup code**: when two-factor sign-in is on, or for an admin with only a passkey ([TWO_FACTOR.md](TWO_FACTOR.md)). `TwoFactor.check` counts the wrong codes, here and at sign-in together.

Email is the weakest method, so it cannot change how a person gets into an account that has a passkey. Without that rule for `add_passkey`, email could add a passkey, and that passkey could remove the old one. The same is true for `add_totp`. With two-factor sign-in on, email is not a method for any action, as at sign-in. A member with no working passkey and no app has nothing stronger than email, so the code is enough for them.

A member with an app or backup codes can remove a lost passkey with a code. A member who has only a passkey and lost it can still sign in with an email link, but cannot add or remove a passkey, or change an email address. An administrator checks who they are, then a superadmin removes the passkey in the console: `User.find_by(email: "...").passkeys.find_by(nickname: "...").destroy!`.

An admin who impersonates a member cannot do any of these actions.

## Add an action

1. Add it to `StepUp::ACTIONS`. Set `email_fallback: false` if it adds, removes or weakens a way into the account.
2. In the controller: `before_action -> { require_step_up(:my_action, return_to: my_path) }, only: :destroy`. `return_to` must be a page that a GET can open, because the person does the action again after they confirm. A JSON request gets a 403 with `redirect_to`.
3. Call `consume_step_up!` after an action that cannot be undone.

Turning two-factor sign-in off and making new backup codes with an app do not use this: those forms ask for a current code each time.

An admin who must set two-factor sign-in up has no passkey and no app yet, so an emailed code is enough for their first one. `/step_up` stays open to them during the setup.

To add a method, add it to `StepUp.methods_for` and give `StepUpController` an action that ends in `complete_step_up`.

## OpenID Connect

- `prompt=login` always asks for a step-up. `max_age` asks for one when the sign-in or last step-up of this browser's session is older. After it, the authorize request continues without the two parameters.
- A person who was not signed in is not asked twice: the sign-in is the proof.
- `prompt=none` with a session older than `max_age` gives the client `login_required`. So does `prompt=login` or `max_age` in an impersonated session, and an id_token from one has no `auth_time`.
- `auth_time` in the id_token is the sign-in or last step-up of the session that authorized the app. The person can remove `prompt` and `max_age` from the URL in their own browser, so a client that sends them must check `auth_time`.
