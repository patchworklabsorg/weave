# Console access

Every production console records who uses it. A console waits until the person who started it signs it in to Weave as themselves. Console1984 then records the session under that person. Nobody else approves it. This applies to production and staging. The Patchwork standard for all apps is `console-access.md` in `patchworklabsorg/internal-docs`.

## Open a console

1. Start the console on the host:

   ```bash
   docker exec -it weave-web bin/rails console
   docker exec -it weave-web bin/rails dbconsole
   ```

2. The console shows a code, for example `QBXN-S8VG`, and waits.
3. Sign in to Weave as yourself. Open `/admin/console_access` and enter the code.
4. Make sure that the page shows your console and host. Then click "Yes, it is mine".
5. The console asks why you need it. Write a real reason, for example "Fix the stuck signup for PWL5A1B2C3D4".

If the page shows a console that you did not start, click "No, it is not mine". That console stops.

```mermaid
sequenceDiagram
  participant C as Console on the host
  participant DB as Weave database
  participant W as /admin/console_access
  C->>DB: open a request (code digest, host, 10 minute expiry)
  C-->>C: show the code
  W->>DB: you enter the code and confirm "it is mine"
  C->>DB: claim the confirmation (once)
  C->>DB: Console1984 session under "Name (PWL id)", with the reason
  C->>DB: each command or SQL statement
```

## Rules

- Any admin with two-factor sign-in can sign in a console, for themselves only. An admin who impersonates a member cannot.
- A code expires after 10 minutes. One confirmation opens one console. A console must claim a confirmation within 10 minutes.
- Weave records the IP address of the confirmation.
- When the console opens, it checks again that the person is an admin.
- Weave stores only a SHA-256 digest of the code.
- The Console1984 username is the person's name and PWL id, for example `Ada Lovelace (PWL23E61E9BA2)`. In production, the PWL id is also the `employeeID` of the person's AD account (see `docs/ACTIVE_DIRECTORY.md`).
- Review the sessions at `/admin/console` (Audits1984).

## The SQL console

In production and staging, `bin/rails dbconsole` does not start psql. It starts an audited SQL console:

- End a statement with a semicolon.
- `\dt` lists the tables. `\d TABLE` lists the columns of a table. `\q` or Ctrl-D quits.
- Console1984 records each statement before it runs. A backslash command is recorded with the SQL that it runs.
- The console warns about and skips any statement that names the audit tables. The database roles below are the real protection.
- Use `--db queue` to open the Solid Queue database.

In development, `bin/rails dbconsole` still starts psql.

## How the records are protected

- **Database roles.** The app signs in as `weave_app`, which is not a superuser. The audit tables (Console1984, Audits1984 and `console_access_requests`) belong to `weave_audit`. `weave_app` can read them and add rows, and can change only the few columns that the app must change. It cannot delete, truncate, drop or rewrite them. This applies to both consoles, because both use the app's credentials. The superuser `weave` has no password and works only inside the db container. The infra repo sets this up (`modules/weave/db-roles.sql`) each time `weave-web` starts.
- **Blazer.** Only superadmins can open `/admin/blazer`. When `BLAZER_DB_PASSWORD` is set, Blazer signs in as `weave_read`, a role that can read the primary database and change no table. If someone changes the password of that role from Blazer, a restart of `weave-web` sets it again. Without that variable, Blazer uses the role of the app.
- **No hiding place.** `weave_app` cannot create schemas or temporary tables, so it cannot put a copy of an audit table in front of the real one.
- **Guards on the columns that can change.** Database triggers allow only the changes that the app makes. A request starts empty, is confirmed or rejected once, and is claimed once. After that, who confirmed it, when and from where cannot change. A command that Console1984 flagged as suspicious stays flagged.
- **Review history.** Every change to an Audits1984 review (its status or notes) keeps the old version in `audits1984_audit_versions`. Only a trigger writes to that table. The table is made by the infra script, not by a migration.
- **Own connection.** The audit records write through their own connection pool (`ConsoleAuditRecord`). A console user who runs `BEGIN` and then `ROLLBACK` cannot roll them back.
- **Encryption.** Console1984 encrypts the recorded commands with Active Record encryption. The production credentials have the `active_record_encryption` keys.

A migration that changes an audit table fails as `weave_app`, because it does not own those tables. For the deploy that brings such a migration, create the flag file `/var/lib/weave/allow-audit-migration` (staging: `/var/lib/weave-staging/allow-audit-migration`) on the host, then restart `weave-web`. `weave_app` owns the audit tables for that one `db:prepare`. The roles script then takes them back and removes the flag. The infra module header has the details, and the step to roll back the module.

## Limits

- The sign-in proves who signed in, not who types. Enter only the code of a console that you started.
- A person with a shell on the host can still run `psql` as `weave` in the db container, or `bin/rails runner`. Do not use them to read or change member data. The one exception is the two-factor reset when no admin can sign in (see [TWO_FACTOR.md](TWO_FACTOR.md)).
- From a console, a person can still write SQL that confirms a new request under another admin's name, because the web app and the console use the same database role. The SQL that does this is recorded in that person's own console session, under their own name, and they cannot remove it.

## Code

- `app/models/console_access_request.rb`: the request, the code and the confirmation.
- `app/controllers/admin/console_access_controller.rb`: the sign-in page.
- `app/models/console_audit_record.rb`: the base class of the audit records, with its own connection pool.
- `lib/console_access/`: the wait for the sign-in, the Console1984 username resolver, the SQL console and the `dbconsole` hook.
- `config/initializers/console_access.rb`: sets the Console1984 username resolver.
