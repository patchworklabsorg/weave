# UI

Weave is the reference implementation of the Patchwork design system. The guide lives in internal-docs: [design/README.md](https://github.com/patchworklabsorg/internal-docs/blob/main/design/README.md) (principles), [tokens.md](https://github.com/patchworklabsorg/internal-docs/blob/main/design/tokens.md), [components.md](https://github.com/patchworklabsorg/internal-docs/blob/main/design/components.md) and [icons.md](https://github.com/patchworklabsorg/internal-docs/blob/main/design/icons.md). This page covers only what is specific to Weave.

## Where things are

| What | Where |
|---|---|
| Tokens and component classes | `app/assets/tailwind/application.css` |
| Fonts (self-hosted Geist, Shantell Sans) | `app/assets/tailwind/fonts.css`, `public/fonts` |
| View helpers (`badge`, `page_header`, `nav_link`, `empty_state`, `form_errors`, `copy_button`, `avatar`, `dl_row`) | `app/helpers/ui_helper.rb` |
| Dates and times (`time_label(time, style)`, styles `:date`, `:datetime`, `:relative`, `:month`, `:day`; `TimeHelper.time_text` in emails), in the viewer's or recipient's zone | `app/helpers/time_helper.rb`, `app/controllers/concerns/viewer_time_zone.rb` |
| Icons (`icon(:name)`, Lucide through `lucide-rails`) | `app/helpers/icon_helper.rb` |
| Layouts | `app/views/layouts/application.html.erb` (member), `admin.html.erb` (admin), `sessions.html.erb` and `doorkeeper/application.html.erb` (focus) |
| Shared partials | `app/views/shared/`: `_head`, `_topbar`, `_account_tabs`, `_sidebar`, `_wordmark`, `_theme`, `_theme_toggle`, `_flash`, `_form_errors`, `_search_form`, `_command_bar`, `_impersonation_banner`, `_staging_badge` |
| Stimulus controllers for the UI | `app/javascript/controllers/`: `flash`, `drawer`, `command_bar`, `clipboard`, `reveal`, `search`, `address_sync`, `keynav` |
| Command bar search | `app/controllers/admin/search_controller.rb`, `GET /admin/search.json?q=` |
| Public ID to page (the prefix map) | `app/services/admin_public_id_lookup.rb`, and `app/services/member_public_id_lookup.rb` for the member pages |
| Keyboard shortcuts of the admin layout | `app/controllers/concerns/keyboard_hints.rb`, `app/views/shared/_keyboard_hints.html.erb`, `app/javascript/controllers/keynav_controller.js` |

## Which layout

| Controller | Layout | Shell |
|---|---|---|
| `Admin::*` | `admin` | sidebar + top bar, content in `.page.page-wide` |
| `UsersController` (except `new`), `PasskeysController`, `TwoFactorController`, `TotpsController`, `BackupCodesController`, `PasswordsController`, `AuthController#me` | `application` | top bar, the view adds `<div class="page">` |
| `HomeController`, `AuthController` sign-in actions, `LoginAttemptsController`, `StepUpController`, `UsersController#new`, `EmailConfirmationsController#show`, `ExpiredPasswordsController`, `SlackOnboardingController`, `BirthdaysController`, `GuardianConsent*Controller`, `EmailChangesController` | `sessions` | one `.patch` on the quilt lattice |
| Doorkeeper | `doorkeeper/application` | same as `sessions` |

## Adding a page

1. `<% content_for :title, "Groups" %>` first. It becomes the `<title>` and the admin crumb. A layout builds its `<title>` with `safe_join`, because `join` escapes the title twice.
2. On member pages wrap the content in `<div class="page">` (`page page-narrow` for a form). Admin pages are already wrapped.
3. Start with `page_header("Groups", lede: "…") do … end`. The one `btn-primary` goes in that block.
4. Cards for each group of content. Tables in `card card-flush`. Lists of things with actions in `.record-list`.
5. For a list that can grow, add `render "shared/search_form", url:, frame:, placeholder:` in the card header, `turbo_frame_tag` around the table, and `params[:search]` in the controller (see `Admin::GroupsController#index`).
6. For an admin page, add it to `app/views/shared/_sidebar.html.erb` and to the `pages` list in `app/views/shared/_command_bar.html.erb`.
7. For an admin list, add `data: { row_link: true }` to the link that opens each row, and `keyboard_hint :list, only: :index` to the controller. Then `j` and `k` move through the rows. On a page below another record, call `set_keyboard_shortcut(:back, path)` in the controller, or with `nil` on a page that shows something only once. A model with a public ID goes in `AdminPublicIdLookup`.
8. Run the request spec. No rubocop on views, but keep the ERB tidy.

## Rules the audit enforces

`spec/ui/view_conventions_spec.rb` checks the rules below that a file scan can hold (dates, the identifier name, tokens, inline styles, emoji and em dashes, confirms on Turbo-off forms, titles, skip links, table wrappers, light-dark tokens, role tests). Run it before you commit a view, and add a check when you add a rule.

- Show every date through `time_label`. No `strftime`, `to_fs`, `l` or `time_ago_in_words` in a view outside the mailers. Inside a `t()` interpolation, where a tag would be escaped, use `TimeHelper::FORMATS`.
- Times are local (the "Times are local" rule in internal-docs `design/README.md`). `time_label` shows a timestamp in `Time.zone`, names the zone, and puts the UTC time in `title`. On a page, `Time.zone` is the viewer's zone while the view renders, and only then (`ViewerTimeZone`: the `tz` cookie that `application.js` sets, then the session zone, then UTC). Actions, models, webhooks and jobs stay in UTC (`config/initializers/job_time_zone.rb`). A form that takes a time adds the hidden `time_zone` field with the `time-zone` controller, names the zone in the hint, and reads the value with `form_time`. In an email, it is the recipient's zone (`ApplicationMailer#mail`, `User#time_zone`); use `TimeHelper.time_text` there. Never call `.utc` in a view or an email. A `Date` (a birthday) never moves with a zone.

- Show an admin control through its policy: `admin_tool record, :query? do` or `admin_policy(record).query?`. Never `current_user.admin?`, `superadmin?` or `owner?` in a view.
- The public identifier is the "Weave ID" everywhere. Not "PWL ID", not "P_ID".
- A form with `data: { turbo: false }` never sees `data-turbo-confirm`. Confirm through the `confirm-submit` controller on the form (`admin/users/index` has the pattern).
- Every layout starts with the `.skip-link` and gives `<main>` the id `main`. Keep both when you add a layout.
- Keyboard focus is an outline (`:focus-visible` in `application.css`). Do not set `outline: none` on a control.
- A long reference block (integration notes, an optional address) folds into `<details class="card">` with the `.card-header` as the `<summary>`.
- Faint text (`text-ink-faint`) is tuned to 4.5:1 on paper and panel. Do not lighten it for effect.


## Dark mode

Every color is a token declared once with `light-dark()`. The theme follows the device by default and switches live with it. `shared/_theme` sets `data-theme` and `data-theme-source` on `<html>` before first paint: a stored `localStorage.theme` of `light` or `dark` pins the theme, anything else means "follow the device". The toggle (`shared/_theme_toggle`) cycles system → light → dark → system. There is nothing to do per page: use token utilities (`bg-paper`, `text-ink-soft`, `border-hairline`) and never a hex or a raw Tailwind palette color.

## Assets

- CSS: `bin/rails tailwindcss:build` (or `tailwindcss:watch` through `bin/dev`). Tailwind v4 scans `app/views` and `app/helpers`; a class only present in a Ruby string interpolation (`"bg-#{name}"`) is not generated. Write the full class.
- JS: `bun run build` (Rollup). New Stimulus controllers must be registered in `app/javascript/controllers/index.js`.

## Not part of the system

- Mailer templates (`app/views/*_mailer`) use inline styles for email clients.
- `public/*.html` error pages are static and self-contained on purpose.
- Engine UIs under `/admin` (Mission Control, Flipper, Blazer, Audits1984) keep their own look.
