# Guardian consent

A member under 18 needs consent from a parent or legal guardian before they use a Patchwork Labs app that requires it, for example Krater budgets. The Slack does not need it: a member under 18 joins the Slack like everyone else. Weave calculates the age from `users.birthday`.

## Birthday and minimum age

Patchwork Labs is for people 13 and older (`User::MINIMUM_AGE`).

- Sign-up requires a birthday and refuses people under 13.
- Accounts made another way (the Slack import, an admin) can have no birthday. `/slack` asks for it before any other step, with the Slack profile birthday filled in when there is one. `/` sends signed-in members there.
- Signing in to an app that requires guardian consent asks for the birthday first, then goes back to the app. Tokens issued before do not stop working, so members are asked at their next app sign-in.
- A member sets the birthday once. Admins can correct it on the admin edit page.
- A member who adds a birthday under 13 loses app access (`AppAccess`, no opt-out), gets no Slack invite, and the admins get `AdminMailer#under_minimum_age`. Weave does not delete the account.

## The flow

```mermaid
sequenceDiagram
  participant M as Member (under 18)
  participant W as Weave
  participant G as Guardian
  M->>W: Opens an app that requires consent, or the callout on /profile
  W->>M: /guardian-consent
  M->>W: Guardian name and email
  W->>G: Email with a link (7 days)
  G->>W: Opens /guardian/:token, reads the page, types their name, consents
  W->>G: Receipt with the same link, to revoke later
  W->>M: Email: the apps that require consent now work
```

- Before 2026-10-30 the Slack invite waited for consent. `bin/rails one_time:invite_minors_held_for_consent` lists the members it held back, and `DRY_RUN=0` sends their invites.
- `/profile` shows a callout that links to `/guardian-consent` while consent is missing. The callout does not block anything.
- `GuardianConsent` keeps one row per request. A new request supersedes the pending one. Weave keeps only a SHA-256 digest of the link token.
- The guardian's name and email, and the typed signature, are encrypted with Lockbox.
- The guardian email cannot belong to a Weave account. A member who is signed in cannot consent from their own session.
- Each grant records the time, IP, user agent and `GuardianConsent::TEXT_VERSION`.
- The requirement ends by itself on the member's 18th birthday.
- The text is in `config/locales/guardian_consent.en.yml`. When the guardian page text changes, change `GuardianConsent::TEXT_VERSION` too.

## Retention

The privacy policy (`Weave::PRIVACY_POLICY_URL`) and the guardian page give these periods. If you change `GuardianConsent::KEEP_AFTER_ACCOUNT_DELETION` or `KEEP_UNANSWERED`, change the policy and the page text too.

- A consent stays while the member has an account. When an admin deletes the account, Weave keeps the consent for 1 year (`account_deleted_at`, `user_id` empty), so there is proof of consent if a question comes later.
- A request that the guardian did not answer, or that a newer request replaced, stays for 30 days after its link expires or it is replaced.
- `PurgeGuardianConsentsJob` runs every day. It deletes these consents and their PaperTrail versions, because the versions hold copies of the encrypted guardian fields.

## Checking that the guardian is real

An email link proves only that someone reads that inbox. A member could give a friend's address. Weave cannot stop that, so it makes it likely to be found:

- The member form and the guardian page say that Patchwork Labs checks some consents by contacting the guardian, and that false details break the Code of Conduct.
- When the guardian consents, `GuardianConsentSignals` sets flags:
  - `same_device`: the guardian page ran in a browser the member signed in with (FingerprintJS).
  - `quick_grant`: consent came within 5 minutes of the request.
  - `member_name`: the guardian's name is the member's own name.
  - `spot_check`: a random 10% of consents with no other flag.
- A shared home IP is normal for a real parent, so the IP is not a flag.
- A flagged consent stands, but waits in the review queue at `/admin/guardian_consents`. For any flag except `spot_check`, Weave emails the admins (`AdminMailer#guardian_consent_flagged`).
- An admin contacts the guardian, then marks the consent as checked with a note, or a superadmin revokes it on the member's page.
- Some apps need more than the email link, for example before Krater gives a budget to a minor. Two things count as a verified guardian: a superadmin records one on the member's admin page (a signed guardian form and a call or video check, with a required note), or the minor passes identity verification with the guardian on the call ("A parent or guardian attended", which needs a granted consent; see `docs/KYC.md`). Apps read it as `guardian_verified` in the directory API (see `docs/OAUTH.md`). A revoke or a new guardian ends it, because it belongs to the consent, and so does a pass that no longer stands.

### The guardian's ID check

With the digital ID path on (`digital_id.no_call_for_minors`, see `docs/KYC.md`, "Digital ID"), the page of a granted consent shows "Next step: confirm who you are", and the receipt email says so too. The guardian shows an ID and a selfie to the ID check provider. Weave checks that the person is 18 or older and that the signed name is on the ID. It stores the result and the date (`id_checked_at`), and no value from the ID. With a pass, the member needs no identity verification call. A guardian who does not want to do the check presses "We want a video call instead" (`call_preferred_at`), and the member then has a call with the guardian. After 3 tries, or with an offline consent, the member has the call too.

This check does not show that the adult is the member's parent or guardian, and it is not the verified guardian check below (`verified_at`). A revoke or a new guardian ends it, because it belongs to the consent.

## Parents on file and the monthly report

A `GuardianContact` is a parent or guardian on file, with their own email and their own choice about the monthly report. A member can have up to 4 (`GuardianContact::MAX_PER_MEMBER`). It is contact data and proves nothing: one granted `GuardianConsent` is still what counts.

- On the consent page, the guardian can ask for the report (the box starts empty) and can add another parent or guardian.
- Weave emails each person who was added and asks if they want the report. They get nothing until they open the link and say yes. That also proves the address (`confirmed_at`).
- A guardian who consented before the reports existed gets none until they turn it on from the link in their receipt. `bin/rails one_time:add_guardian_contacts` puts them on file (`DRY_RUN=0`), and with `ASK=1` also emails them the question.
- Every report has a link to stop it, and works with the mail program's unsubscribe button (`ReportPreference`).
- Admins see the list of members at `/admin/guardian_contacts`, and add, correct, remove or change the choice on the member's page. A name or address shows and changes only after a break-glass. An admin can turn the report on only for a confirmed address. A new address is asked again.
- A report goes out only while the member is under 18 and has a granted consent.

The app writes the report and Weave sends it: see "Monthly reports API" in `docs/OAUTH.md`. The contacts go when the member turns 18 or deletes the account, like the consents.

## Revoking

The guardian can take the consent back from the link in the receipt. A superadmin can revoke it from the user's admin page. Weave then:

1. Removes app access (`RevokeLostAppAccessJob`).
2. Emails the member.
3. Emails the admins when the guardian revoked it (`AdminMailer#guardian_consent_revoked`). The Slack does not need consent, so the Slack account does not change.

## App access

Every OAuth app requires guardian consent for members under 18 (see `AppAccess`). The check comes before the code of conduct check. The authorize endpoint sends the member to `/guardian-consent` to ask for consent. Their existing tokens stop working while consent is missing.

A superadmin can opt out one app on the app's admin page (`oauth_applications.requires_guardian_consent`).

## Admin tools

On the user's admin page, in "App Access":

- Any admin who can manage the user can send the request again.
- A superadmin can record consent given offline, for example on a paper form. A note that says where the form is is required.
- A superadmin can revoke the consent.
