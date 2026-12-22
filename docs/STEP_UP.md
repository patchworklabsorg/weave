# Step-up

A sensitive action needs fresh proof of who the person is, not only a live session. The person confirms at `/step_up` and goes back to the page they came from. The proof is on their `user_sessions` row (`last_step_up_at`, `last_step_up_action`). It is good for 15 minutes and for one action.

## Actions

`StepUp::ACTIONS` is the list.

| Action | Where | Emailed code when the member has a passkey |
| --- | --- | --- |
| `add_passkey` | `PasskeysController#options`, `#create` | No |
| `remove_passkey` | `PasskeysController#destroy` | No |
| `email_change` | `EmailAddressesController#create`, `#make_primary`, `#destroy` | No |
| `oidc_reauth` | `prompt=login` and `max_age` at `/oauth/authorize` | Yes |

An admin changes their own email on their profile too: the admin panel does not take it.

Removing a passkey and changing or removing an address use the proof up. The next one needs a new proof.

## Methods

- **Passkey**: always, when the member has one that works. User verification is required.
- **Emailed code**: eight digits, to the primary address. It works once, for 10 minutes, in the session and for the action it was asked for. It stops after five tries. A new code can be sent each minute. Weave stores only a keyed hash, and the mail job holds the code encrypted.

Email is the weakest method, so it cannot change how a person gets into an account that has a passkey. Without that rule for `add_passkey`, email could add a passkey, and that passkey could remove the old one. A member with no working passkey has nothing stronger than email, so the code is enough for them.

A member who lost their only passkey can still sign in with an email link, but cannot add or remove a passkey, or change an email address. An administrator checks who they are, then a superadmin removes the passkey in the console: `User.find_by(email: "...").passkeys.find_by(nickname: "...").destroy!`. Backup codes (#86) will remove this step.

An admin who impersonates a member cannot do any of these actions.

## Add an action

1. Add it to `StepUp::ACTIONS`. Set `email_fallback: false` if it adds, removes or weakens a way into the account.
2. In the controller: `before_action -> { require_step_up(:my_action, return_to: my_path) }, only: :destroy`. `return_to` must be a page that a GET can open, because the person does the action again after they confirm. A JSON request gets a 403 with `redirect_to`.
3. Call `consume_step_up!` after an action that cannot be undone.

To add a method (TOTP, backup codes), add it to `StepUp.methods_for` and give `StepUpController` an action that ends in `complete_step_up`.

## OpenID Connect

- `prompt=login` always asks for a step-up. `max_age` asks for one when the sign-in or last step-up of this browser's session is older. After it, the authorize request continues without the two parameters.
- A person who was not signed in is not asked twice: the sign-in is the proof.
- `prompt=none` with a session older than `max_age` gives the client `login_required`. So does `prompt=login` or `max_age` in an impersonated session, and an id_token from one has no `auth_time`.
- `auth_time` in the id_token is the sign-in or last step-up of the session that authorized the app. The person can remove `prompt` and `max_age` from the URL in their own browser, so a client that sends them must check `auth_time`.
