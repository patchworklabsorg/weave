# Account merges

One person can sign up twice with two emails. A merge moves the duplicate account into the account that the person keeps, then deletes the duplicate. The code is in `app/services/account_merges.rb`.

## How it works

1. A superadmin opens `/admin/account_merges/new`, names the account to keep and the duplicate, and writes a reason.
2. Weave emails a link to the primary address of each account. The owner opens each link and confirms. Either link can also stop the merge. The links work for 7 days. A link stops working if the email of its account changes.
3. A superadmin completes the merge. Weave checks the blockers again and does everything in one database transaction. A merge can't be undone.

The page of one owner shows the other address masked, so a wrong choice by an admin does not show one person the email of another.

The merge asks for no sensitive data access ([SENSITIVE_DETAILS.md](SENSITIVE_DETAILS.md)): that gate protects sensitive details, and this page shows none. The controls are the superadmin check, the reason, the two owner confirmations and the permanent record.

The record names who asked, who completed or stopped the merge, and what moved: a count for each kind of record and the database IDs of the rows. Rows that moved name the account that stays, so this list is the only place that says which ones came from the duplicate. Activity rows are only counted. The export of a member's data lists the old Weave IDs.

## The old Weave ID

An account has one `sub`. After the merge it is always the ID of the account that stays. Tokens never carry the old ID, and the app's tokens for the old account end, so an app never sees one session change its `sub`.

The old ID is an alias. These accept it and answer with the account that stays:

- the directory API and the shipping address API (the answer has the new `sub`)
- the Thread Count project events API
- the profile photo URLs
- the admin user page (it redirects) and the admin searches

Services get a `user.merged` webhook with `id` and `previous_id` (see [WEBHOOKS.md](WEBHOOKS.md)). An app that does not listen sees the person as a new user at the next sign-in, until it moves its record.

## What moves

| Data | What happens |
|---|---|
| Confirmed emails | Move as secondary emails, and sign in to the account that stays |
| Unconfirmed emails | Deleted |
| Manual groups | Move with their expiry. If both are members, the row of the account that stays wins |
| App access, app roles, patch roles, permissions on groups, app ownership, addresses, social profiles, funder consents | Move when the account that stays has none for the same app, role, group, type, provider or funder |
| Developer apps | The account that stays becomes the owner. Collaborations move, except on an app that it manages already. Open invitations to a confirmed email stay open. Developer mode goes on if the duplicate had it on |
| Grants, participation, Thread Count, guardian consents, activity, email log, address reads, sensitive data accesses, admin edits, impersonation log | Move |
| Demographic answers | Move sealed, or are withdrawn when the account that stays has answers |
| Birthday, phone number, pronouns | Fill an empty field only |
| Slack | Moves when the account that stays has no Slack. Otherwise its own link stays, and an admin deactivates the second Slack account |
| Sessions, app tokens, passkeys, two-factor app and backup codes, sign-in links, email change requests, data exports | Deleted. A passkey holds the user handle of its own account, so it can't move |
| Open sign-ins to apps | Deleted. An app with a [session revoker](SESSION_REVOKERS.md) gets a call to end the session of the old Weave ID |
| Earlier identity and residency checks | Stay as audit records without a link, as in an account deletion. Images are deleted. The merge record lists the IDs of the identity checks |
| PaperTrail history | Stays under the old database ID, which the merge record keeps |

## What stops a merge

A merge never decides about trust or identity. A person settles these first, or keeps the other account:

- one of the accounts is locked or not active, or has an open deletion request
- the duplicate has, or had, a staff role or an admin tier, or is linked to Active Directory
- the duplicate has a Knot, or is the only one with identity checks
- the duplicate has an open identity or residency check, or one closed as ineligible
- the duplicate failed an identity check and the account that stays is not verified, because the wait and the excluded verifier must not disappear
- the duplicate was found not to be a US resident and the account that stays was not
- the duplicate has two-factor sign-in and the account that stays does not
- the birthdays differ
- a guardian gave consent for both accounts (a request that no guardian answered is replaced), or revoked it for one account after giving it for the other
- both accounts took part in the same program in the same year
- one account vouched for the other, one person vouched for both, or both vouched for the same person
- another open merge keeps the duplicate

## Deleting the account that stays

The deletion pipeline also deletes the merge record, the alias and the PaperTrail history of each account that was merged into it. Weave sends a `user.deleted` for each old ID too.
