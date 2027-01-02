# Inspect and configure skills and tools

Browse skills, read instructions or references, inspect tool readiness, and save supported configuration with confirmed readback.

Feature ID: `administration-skills-tools`.

## Sub-features

- `administration-skills-tools.lock` — Lock or unlock a skill against agent edits
  from its existing detail actions, with captured-profile acknowledgement and readback.
- `administration-skills-tools.hub-updates` — Check reported updates for installed Hub skills, run per-skill updates via `POST /api/skills/hub/update-one` (failing closed on 404/405 without falling back to bulk update) or run the existing group update in the captured profile, and honor `.hub/lock.json` `hub_name` identity on Hub uninstall and update actions.
- `administration-skills-tools.library` — Browse and read skill instructions, keyed by `path ?? name` (so revoked skills colliding with clean skill names render cleanly without crashing), forwarding `path` on `skills/content`, `skills/lock`, and `skills/toggle`, showing full unclipped revocation notices, disabling edits/locks/toggles on revoked rows, and excluding revoked skills from pickers. Hub Skill Preview also fetches `GET /api/skills/hub/scan` to show security scan verdicts, findings, `files`/`repo`/`tags`, block `policy: block` / HTTP 409 installs, and confirm `policy: ask` installs explicitly.
- `administration-skills-tools.readiness` — Inspect setup requirements and capability state.
- `administration-skills-tools.configure` — Save supported tool settings with confirmed readback.
- `administration-skills-tools.filter` — Find enabled capabilities or setup gaps,
  and reach hosted app accounts or MCP configuration from the same menu.

- `administration-skills-tools.plugins` — Inspect installed plugin versions, declared install capabilities (`inspect.capabilities` + `install.capability_consent`), live hot-reload activation receipts (`platforms_restarted`, `live_now.dashboard_apis`, `dashboard_api_failed`), and cached update/pin information; manually update eligible installed plugins, inspect mixed results, and confirm explicit `force: true` overrides when disabling or removing a plugin running another profile.

## How to get to it (user POV)

Open **Skills and tools** or **Agent plugins** directly from **Hermes administration** (under **Capabilities and automation**) or from **Bot settings**. In **Skills and tools**, switch between **Capabilities** and **Installed skills**, or tap the visible **Skill Hub** and **Skill library** chips directly below the mode selector. A composer skill eye also opens its reader.

Use Show capabilities to narrow the list to Enabled or Needs setup. These filters
keep enabled and configured separate; neither asserts that a tool successfully
executed. The **Manage capabilities** (`⋮`) menu provides sibling shortcuts to
**Agent plugins**, **Connected apps** and **MCP connectors**. Returning from any
linked screen refreshes the selected inventory.
The tool row's icon-only setup action opens its owning editor.

Tap **Skill Hub** in **Skills and tools** (or search **Skill Hub** in Administration) to browse and install skills. Its installed-Hub
section shows reported update names beside the icon-only Update installed Hub
skills action; pulling down to refresh reloads both the Skill Hub catalog and
installed Hub skill updates. Checks leave catalog browsing and search
usable. Automatic availability checks stay quiet; an explicit pull-to-refresh
or retry morphs into the header Wing until success or failure. Failed checks
have their own morphing retry control inside the error notice and do not
replace the catalog. “No Hub skill updates reported” does not
claim every install is current: Hermes omits unavailable or invalid installs.
Long reported-name lists scroll within a bounded frame with a visible scrollbar.
Error and empty messages take their natural height in the page scroll.

Update installed Hub skills confirms the existing profile-wide operation. Cancel
preserves the check and its result. Dispatch retires older availability, opens
the operation result, and shows progress through inventory/catalog readback and
an independent availability recheck. A dispatch receipt alone is not proof that
all updates completed. Availability checking may take up to two minutes per
request because Hermes contacts recorded sources.

For installing, updating, or removing a plugin across one or multiple profiles,
tap the **Install / update** or **Remove** (trash) icon in a plugin's detail
toolbar or install confirmation dialog to open the unified multi-profile screen
with **only the current profile pre-selected**, or **long-press** that same icon
to open it with **all eligible profiles pre-selected** (no separate layers
shortcut or duplicate **Deploy to profiles** card is needed). When a newer
version is detected on a plugin detail page — either via Hermes's
`update_available` metadata or, for Wing Companion on a tracked channel
(**Official Hermes catalog** or **GitHub main (tarkilhk)**), when the active
channel's latest release version exceeds the installed version — the **Update**
icon button moves out of the top-right toolbar and into the trailing slot of
that update or active channel row with Studio's solid accent fill (retaining
its tooltip, semantics, tap and long-press multi-profile actions, and omitting
the redundant top update card for active Wing channel updates); **Deploy Wing**
likewise derives active-channel version updates from the same `ProfilePlugin`
policy so outdated Wing profiles display `Update available` and are included in
**Needs sync**. The screen offers
an **Install / sync | Remove** mode toggle, per-profile selection (profile rows
stay tappable while per-profile inventories are still checking, preserving user
selections when checks settle and automatically pruning only rows that turn out
unreachable or non-removable) and
quick-select chips like **All** / **Needs sync** or **All installed** /
**Disabled**, explicit profile-list confirmation for removals, and sequential
execution with live `StudioOperationBanner` progress and per-profile results
(navigating back while a batch runs keeps the deployment alive and docks a
hovering status card at the top of the app that re-opens the live deploy screen
on tap and preserves mid-batch security/capability review prompts and settled
outcomes; chat-card re-approval icons appear only after deployment settles and
is clickable, with a single global icon action beside the profile filters that
opens one `default` chat prompt to approve `conversation.cards` across all
profiles that need it when two or more require approval). Wing Companion can
also be managed from the **Wing companion plugin** row in **Agent plugins** or
the [Wing plugin section in App settings](app-preferences-backup.md).

**Agent plugins** switches between **Installed** and **Market** tabs, with
icon-only **Install plugin from Git URL** (`+`) and **Update installed plugins**
actions in the top bar and pull-to-refresh (`StudioRefresh`) on both tabs. Both tabs render their full
layout from the first frame — keeping the tab bar, **Wing companion plugin**
and **Auto-apply plugin updates** controls, search field, and single-row
horizontal filter strip (**All**, **Custom**, **Enabled**, **Updates**,
**Bundled**) anchored while shared pulsing skeleton placeholders reserve the auto-update detail
and plugin list slots until reads settle in place under the shared header Wing.
The **Installed** tab groups user-installed plugins (including git-cloned
installs reporting `source: "git"`) above a collapsible **Bundled with Hermes**
section, and clamps multiline descriptions to two lines in the list (tap a row
to read the full description, settings, tools and provenance). An empty
installed list offers direct **Browse plugin Market** and **Install from Git
URL** actions. Confirming a Market or Git URL install opens the unified multi-profile
**Deploy** screen with live `StudioOperationBanner` progress (and keeps a hovering
status card if you navigate back). When Hermes blocks an install on a security
scan, Wing presents the shared security-scan findings dialog with severity
filters and allows retrying with explicit amber download-caution confirmation
(`force: true`) only for a `caution` verdict; `dangerous` verdicts remain
blocked and cannot be forced.
When an installed plugin bundles skills, open **Included skills** on the plugin
detail page to filter, select/deselect individual skills, open each skill's full
`SKILL.md` in `SkillDocumentViewer` via its icon-only eye action (with a pinned
bottom enable/disable switch and no three-dot overflow menu), and persist only
changed toggles through stock `PUT /api/skills/toggle`. On the plugin detail page, the header context row preserves live profile switching (showing pulsing skeleton placeholders while the switched profile's inventory loads, and an inline **Install Wing Companion** action when switching on `wing` to a profile where it is not yet installed), and the top **Enabled** card displays the currently installed version, tracking channel and short commit SHA above the fold. For Wing Companion installs, switching from a pinned or catalog copy to unpinned **GitHub main (tarkilhk)** removes the pinned install metadata first and reinstalls unpinned `tarkilhk/wing-hermes-plugin` so stock Hermes does not silently retain the old pin, verifies the post-install channel and version, restores enabled `wing_a2ui`/`wing_email` toolsets, and notes if `conversation.cards` needs re-approval under **Chat cards**. Updating a user-installed plugin (from the top-bar
update icon or in-page update row) or switching Wing Companion's update channel
(between **Official Hermes catalog** and **GitHub main (tarkilhk)**) keeps the
shared top-right header Wing active and immediately opens the shared
`StudioOperationBanner` pulsating status card pinned at the top of the screen
(no progress ring or duplicate Wing) through dispatch, review dialogs and
inventory readback (pausing its pulse cleanly during capability-consent or
caution security-scan confirmation), then settles into a green success
confirmation (including concise live-reload details for live-only updates) that
auto-dismisses after 5 seconds or on manual close without leaving permanent
green success clutter. Batch plugin updates, maintenance review updates,
repository inspections, Skill Hub install/update/uninstall dispatch, running
`AdminActionPage` server jobs, capability toggles, and tool/speech provider
setup use the same `StudioOperationBanner` feedback contract. Persistent activation receipts carrying **Next session**,
**Needs restart** or bundled **Skills** details remain visible below until
manually dismissed via their icon-only close action, and the **Live now**
receipt separates active skills (green check) from disabled skills (muted
strikethrough with a `Disabled` pill), while provenance displays **Installed
from** only when Hermes reports a safe installation source and a full
commit ID together. Catalog entries and release availability are separate. Tapping the trash icon on a
user-installed plugin's detail page opens the multi-profile screen directly in
**Remove** mode with only the current profile selected; long-pressing the trash
icon opens it with all removable user installations selected. Bundled and
not-installed rows stay muted and disabled, and confirming opens an explicit
destructive confirmation naming the selected profiles before uninstalling
sequentially.
Update runs the server's bounded unattended update operation for the captured
profile. Held/pinned installs stay unchanged; failed, skipped and review-required
items remain individually visible beside successful updates in a compact,
dismissible receipt. Tap any matching row to open its plugin detail page (or
**Wing companion plugin** for a pinned Wing install), or use the row's icon-only
update action on review-required items to review widened capabilities or caution
security-scan findings and apply the update directly in Wing. Explicit Hermes
refusals (such as updates declaring new Python dependencies that stock Hermes
restricts to terminal `hermes plugins update <name>`) display Hermes's error
message while keeping inventory usable; when Hermes names a concrete
`hermes plugins ...` command (or skips a plugin with no provenance that can be
adopted via `hermes plugins adopt <name>`), Wing also offers an explicit
approval dialog that opens a new Hermes chat in the captured profile to run that
approved command. Progress
remains visible through inventory
readback. A known result survives unavailable readback; refresh confirms current
inventory before another update. Opening the page does not enable automatic updates.

A failed inventory read has one icon-only Retry inside its notice. The header
Refresh action returns after recovery; read-error copy does not repeat the
instruction. Pending reads use the header Wing. The capability session, screen
and narrow-layout suites cover recovery and enlarged text.

## Driving it with Wing harnesses

Run `flutter test --no-pub -j 2 test/admin_plugins_detail_and_market_test.dart` for installer provenance, missing revisions and unsafe URLs.

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/profile_skill_updates_test.dart test/hub_updates_deadline_test.dart
  flutter test --no-pub test/profile_skills_session_test.dart test/administration_tool_setup_test.dart test/skill_reader_session_test.dart
  flutter test --no-pub test/profile_capabilities_screen_test.dart test/studio_selection_test.dart
  flutter test --no-pub test/profile_plugins_session_test.dart test/admin_plugins_detail_and_market_test.dart test/admin_plugin_deploy_test.dart test/plugins_view_dependency_guard_test.dart
  ```

- **Android `slash`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py slash --output build/feature-verification/administration-skills-tools
  ```

- **Android Hub updates:** drive the real administration route, held check,
  error/retry and confirmation cancellation in both themes at standard and
  extra-large text. Then open the native search keyboard and exercise group
  update, result/readback and empty recheck at dark extra-large text. Fixture results do not update a deployed server.

  ```sh
  python3 scripts/test_journeys.py --case 'Hub skill update checks keep browsing and group updates scoped' --capture-frames --output build/feature-verification/hub-skill-updates
  ```

## Gotchas

Enabled does not mean ready. Bundled instructions are read-only. A successful skill reader does not establish that an external tool can execute.

Skill documents opened from a completed tool call preserve the instructions that
call actually received. Updating installed instructions must not rewrite that
historical document. Hermes can reload changed instructions during a chat; Wing's
library re-reads saved content and no new-chat step is required.

Refreshing skills does not rebuild a saved conversation's system prompt. Stock
Hermes currently exposes prompt refresh through its operator CLI only; see
[refreshing saved prompts](../ADMINISTRATION.md#refreshing-saved-prompts).

Skill lock state is separate from provenance and enablement. Locking leaves the
user’s existing manual editing rights intact. The lock action shows progress
through readback; an uncertain response requires refreshing before another write.
`hermes023_administration_test.dart` covers these boundaries, refusal after a
changed observation, and both themes at normal and enlarged text.

Plugin update metadata is cached; an absent update flag does not prove the install
is current. Batch update results use their own per-item receipt, not the enable
switch acknowledgement. Updated plugins reload; new Python tools apply to new
sessions. Host plugin tests cover held dispatch/readback, mixed outcomes,
uncertain-result recovery and both themes at normal/enlarged text. They do not
update production installations.

For plugin maintenance through Android connected to an existing production gateway,
use the [selected Hermes production recipe](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway).
Its named outcomes and stated prerequisites distinguish real production actions
from fixture recovery coverage.

If a skill reference cannot be opened, its eye control shows a transient error
nearby and stays available for retry. The current skill document remains open.
`test/skill_document_viewer_test.dart` covers held reads, failure, retry and
retirement of an older reader.
