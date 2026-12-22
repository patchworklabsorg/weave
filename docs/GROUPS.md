# Groups

A group is a named set of users. This page is the reference for how groups work. The design and its reasons are in [designs/nested-groups.md](designs/nested-groups.md), and what apps see is in [OAUTH.md](OAUTH.md#group-claims).

## Teams and access groups

Each group has a `purpose`:

| Purpose | What it is for | Apps |
|---|---|---|
| `team` | The org chart: who works together | Can't link to it, and never see it |
| `access` | Who may use an app | Link to it with an access grant or an app role, and see its slug in the `groups` claim |

Put people in teams, and put teams inside access groups. Then a change to the org chart can't change what an app sees, unless someone changes what is inside the access group.

The system groups (`everyone`, `staff`, `admins` and the others, see `SystemGroups`) follow user attributes. They are always access groups.

## Groups inside groups

A group can be inside another group (`GroupNesting`). A member of the inner group counts as a member of every group above it.

```mermaid
flowchart BT
  design[team: design] --> product[team: product]
  product --> figma[access: figma-users]
  staff[access, system: staff] --> eng[access: eng-tools]
  figma -. linked .-> FigmaApp[(Figma app)]
  eng -. linked .-> Tools[(Internal tools)]
```

- A team goes inside a team or an access group. An access group goes inside an access group, never inside a team.
- A system group can go inside an access group. Nothing goes inside a system group.
- A chain has at most 6 groups (`GroupGraph::MAX_LEVELS`), and a group is never inside itself.
- A deleted group leaves the graph. Its nestings go too, and a recovered group does not get them back.

Change it on the page of a group, under "Groups inside this group" (`GroupNestingPolicy`):

- A superadmin puts any group inside any other that the rules allow, at `/admin/groups`.
- A manager does it between teams at `/groups`. They must manage the parent, the child and every group inside the child. They can't change what is directly inside an access group, or inside a team that holds a grant on another group. But when their team is inside an access group, a team that they put in it gets that access too.
- New nestings and moves need the `group_nesting` feature flag. With the flag off, only a superadmin can take a group out. What is nested already stays in effect.
- A move is one change, so people who keep their access through it keep their app sessions.

## Direct or effective membership

A **direct** member has a row in `group_memberships`. An **effective** member is a direct member of the group or of any group inside it (`effective_group_memberships`).

| What reads membership | Uses |
|---|---|
| App access (`AppAccess`), access grants | effective |
| `groups` claim and `roles` claim | effective |
| Directory API, `?group=` and `?role=` | effective |
| Patch roles, the `patches` claim and `?patch=` | direct |
| Code of Conduct and Slack waivers | direct |
| Webhooks `group.member_added` and `group.member_removed` | direct |

Waivers and patch roles reach direct members only, so nobody gets one because of a change to another group.

A membership with an `expires_at` in the past grants nothing at any level. When several ways lead to a group, the latest expiry counts.

## Permissions

A superadmin can do everything with a group. Other people need a grant (`GroupGrant`), which a superadmin gives in the "Permissions" section of the group page in `/admin/groups`. A plain admin gets nothing from being an admin.

| Permission | Lets a person |
|---|---|
| `view` | see the members, on `/groups/<slug>` |
| `manage_members` | the same, and add and remove members (a removed person also loses what they held through the group), decide access requests, and put teams inside teams they manage |
| `link_apps` | link the group to an app they own, and choose the app's name for it |

- A grant names a user, or a group. A group's grant goes to all its effective members.
- A recursive grant also covers every group inside the group.
- A grant can have an end date. It is not a membership: the holder does not have to be in the group, and removing them as a member leaves the grant.
- Only a superadmin adds a member to a group that waives onboarding steps, holds patch roles, or holds a grant on another group (itself or through a group above it). Only a superadmin changes what is inside an access group.
- Nobody manages the members of a system group by hand.

`GroupPermissions` answers every question: `can?(user, permission, group)`, `groups(user, permission)` and `holders(permission, group)`.

## Apps and their owners

A superadmin names the owners of an app on the app page in `/admin/oauth_applications` (`AppOwner`). On `/apps/<id>/access`, an owner links and unlinks the access groups on which they have `link_apps`, and sets the names the app sees (`AppGroupName`). Owners change no other setting of the app.

The `groups` claim holds slugs until an owner turns names on. See [OAUTH.md](OAUTH.md#group-claims).

## How the tables stay right

`group_closures` and `effective_group_memberships` are derived. Only `GroupGraph` writes them, in the same transaction as the change:

```mermaid
sequenceDiagram
  participant C as Caller
  participant G as GroupGraph.mutate!
  participant DB as Postgres
  participant J as RevokeLostAppAccessJob
  C->>G: save or destroy a membership, a nesting or a group
  G->>DB: advisory lock, then the change
  G->>DB: rebuild the rows of the users and groups it touched
  G->>DB: commit
  G->>J: one job for each user who lost a group
```

- `Group::Membership`, `GroupNesting` and `Group` call it from their callbacks, so save and destroy them as usual.
- Never use `update_all`, `delete_all`, `update_column` or raw SQL on these tables. They skip the callbacks, and someone keeps access they lost. `spec/security/group_graph_writes_spec.rb` looks for them.
- To move a group, put the delete of the old nesting and the new nesting in one `GroupGraph.mutate!(graph: true)`. People who keep access through the move then keep their app sessions.
- `GroupGraphCheckJob` rebuilds everything each night. It should find nothing. When it repairs a row, it fails with the row in the message: look for it in `/admin/jobs`, and find the code that wrote around `GroupGraph`.

To go back to direct memberships in an emergency, take every group out of its parents: `GroupNesting.find_each(&:destroy!)` in the console.

After you roll production back to an image from before these tables and then forward again, run `GroupGraph.rebuild_all!` in the console. The old code changes memberships without them, and the nightly check is up to a day away.
