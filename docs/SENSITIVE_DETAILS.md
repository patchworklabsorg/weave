# Sensitive member details

Weave records each time staff see a member's sensitive details, with a reason (issue #92). The record is a `SensitiveDataAccess` row. Stored ID images have a stricter process with two key holders: see "The ID image and break-glass" in `docs/KYC.md`.

The sensitive details are the legal name, birthday, phone number, guardian name and email, and the location, IP address and fingerprint of each session.

| Where staff see them | How it is recorded |
| --- | --- |
| The admin user page and its edit form | Hidden until the admin gives a reason. That admin then sees the details of that member for 24 hours (`SensitiveDataAccess::WINDOW`). |
| `/identity/verifications/:id` and its call page | Automatic, when the page shows the details. |
| `/admin/guardian_consents` | Automatic, for each member in the queue. |

- An automatic record does not open the admin user page. It is written once per member and reason in 24 hours.
- Your own details are never hidden from you, and looking at them is not recorded.
- The edit form leaves out the hidden fields. An update that sends one without an open access is refused, and nothing is saved.
- The member sees the time and the reason on their account page and in their data export, but not who looked. Admins see who looked on the admin user page.
- A row can't be changed. The rows are deleted with the member's account.

Not covered: Blazer queries, the console and impersonation. Each has its own log.

The admin layout turns off Turbo's hover prefetch, so a hover on a link does not record an access. Keep it off on any layout that links to a page that records one.

To add a sensitive field to the admin user page, show it only when `glass_broken?` is true, and add it to `Admin::UsersController::SENSITIVE_FIELDS` if the form can change it. For a review page that must show details, call `SensitiveDataAccess.record_routine!` before the page renders.
