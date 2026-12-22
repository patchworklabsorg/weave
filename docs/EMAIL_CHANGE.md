# Primary email change

Sign-in links go to the primary email, so control of that address is control of the account. A signed-in browser alone cannot change it.

1. The member confirms a second address at `/profile/edit` and selects "Make primary". Weave asks for one of the member's passkeys. An email link does not replace the passkey, so a member with no passkey adds one first.
2. The old address gets a link. The page behind it approves or cancels the change.
3. After the approval, the new address gets its own link. The page behind it confirms or cancels the change.
4. The change is done. The old address gets a notice, and stays on the account as a secondary address.

## Rules

- A request expires 24 hours after it starts. A new request cancels the one before it.
- The request stops when the account is locked, when the new address is removed, or when the primary email changes in another way.
- Opening a link changes nothing, because mail scanners open links. Each step is a button.
- Adding a passkey needs no step-up yet (issue #87), so a passkey that was just added counts. A stolen session can add one, but the approval from the old inbox still stops it.
- Sign-in links that were sent before the change stop working when it completes.
- `PATCH /profile` ignores `email`.
- An admin cannot start a change while impersonating a member. An admin can still set a member's email in the admin panel. That is the path for a member who lost the old inbox.
- The tokens are encrypted with Lockbox and found through a blind index. `LinkTokenPath` keeps them out of the logs.
- `Rack::Attack` limits each IP to 3 requests an hour, and to 10 page loads or steps in 5 minutes.

## Code

| Part | File |
| --- | --- |
| Request and steps | `app/models/email_change_request.rb` |
| Start, with the passkey | `EmailAddressesController#make_primary` |
| Link page | `app/controllers/email_changes_controller.rb` |
| Emails | `app/mailers/email_change_mailer.rb` |
| Browser code | `app/javascript/controllers/passkey_step_up_controller.js` |
