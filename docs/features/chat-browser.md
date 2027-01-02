# Find and organize chats and projects

Filter and open the intended chat, manage its project or row actions, and return to the retained browser after a change or failed read.

Feature ID: `chat-browser`.

## Sub-features

- `chat-browser.find` — Search and filter chats and projects. Rows display compact icon-only source cues for server-reported origins (Wing feather mark for server-confirmed Wing sessions/clients — including optional Hermes Wing plugin 0.6.0+ server-side Wing-session attribution when available — mobile, desktop, web, CLI, Telegram, Discord, Slack, WhatsApp, scheduled, subagent, etc.) and an icon-only fork cue when Hermes explicitly confirms `parent_session_id`.
  The saved grouping and sort order apply immediately as the initial chat list
  loads. Once loaded, live updates keep rows in place until a refresh, return
  to Chats or explicit sort choice establishes a new order.
  Working status includes detached child tasks and background processes known
  to the connected gateway. Recents uses the same captured profile and saved
  conversation when opening that work; discovery does not attach the chat. After reconnect, a matched finished task stops counting as active. Missing results remain unconfirmed.
  Connection outages appear once in Alerts; Recents keeps cached chats visible
  without an inline outage message. Open the alert or status icon for connection
  details and retry. Partial refresh failures on available transports still show
  one summary. An unavailable catalog is not presented as an empty chat list.
  Pull down at the top of Recents to refresh, including short or empty lists.
  Partial-load warnings also offer an icon-only Retry action. Both use the same
  workspace refresh, retry failed reads immediately and keep known cards usable
  while the header Wing indicates progress. A failed retry keeps recovery
  available; successful reads clear the warning.
  Recents suspends its display work while Wing is paused and catches up previews
  and unread state on resume. Repeated connection updates reuse unchanged saved
  message summaries; edits still replace them.
  Project names and icons stay visible while invalidated metadata refreshes or
  a project read fails. A successful refresh applies reassignment or removal to
  both opened and unopened chats.
  The opened chat's confirmed title updates its cached row without fetching
  the chat catalog. Returning to Chats immediately uses that title and its known
  project for the initial preview; the normal entry read then confirms grouping.
  Global session-change signals do not refresh unopened chats or rescan the list.
  Once the workspace is ready, Wing prepares Recents quietly in the background.
  Opening it reuses the shared catalog or joins preparation already underway;
  an early visit retains loading feedback until the initial read settles.
  Hidden Recents does not poll, and warm-up does not repeat on every app resume.
  Inside an active Recents switching visit across chats, Bot Chats and hosted
  groups, already-admitted conversations retain their frozen left/right order
  while updating metadata in place so edge ripples stay directionally accurate
  (brand-new active conversations prepend at index 0; older recovered entries
  append without displacing existing slots). On wide two-pane layouts
  (`>= 840dp`), both chats and groups open inline in the Recents detail pane.
- `chat-browser.inbox` — Find filed scheduled results in Recents under the **All recent** or **Inbox** filter pills (with unread badge count, **All** / **Unread** filter chips, bounded-batch **Mark all read** via `inbox.read`, **Failed** status badges, per-routine `job_id` folding with expandable older-run summaries, Archive + Undo gated strictly on `inbox.list`'s `archive: true`, and a dedicated empty state linking to **Routines**). The Hermes
  Inbox label identifies the run, its age reflects delivery time, and unread
  results stay visible beyond 24 hours. Open the original run with its saved
  history. A finished run accepts replies in that same conversation; Hermes
  changes its execution policy on the first reply. A run still executing stays
  read-only until a fresh Inbox observation confirms completion. When its saved
  answer comes into view, Hermes confirms the shared read state used by the app
  and Webapp. New unread Inbox deliveries while connected can also post a native Android notification when **App settings → Notifications → Routine Inbox** is enabled.
- `chat-browser.open` — Enter the captured row immediately.
- `chat-browser.organize` — Change a chat or project and retain browser state. Archiving a chat offers a scope-bound Undo snackbar calling unarchive. Shared projects (`projects.set_agents`) let multi-profile users choose which agents share a project in create/edit dialogs, and deleting a shared project defaults to **Remove from this agent** (preserving it for other agents) with an explicit secondary **Delete for all agents** option. The current-project card in Move to project has an icon-only cross to remove a chat from its project. Confirmation moves it to the captured profile's default folder, keeping messages and drafts. New projects start in the captured profile's default folder and propose a kebab-case subfolder as the name changes; typing or choosing a location keeps that override. Conditional `If-None-Match` / `304 Not Modified` caching on `/api/sessions*` and `/api/projects/tree` avoids re-downloading unchanged lists while preserving explicit refresh feedback.

## How to get to it (user POV)

Choose Chats in the drawer. Search or filter by profile and project, tap a row to open it, use row actions to organize it, or long-press New chat to reveal New project.

Choose **Recents** in the drawer to see **Hermes Inbox** results from the
connected instance's profiles. New results use **New result**, and an active
run can also say **Running**. The newest 200 filed runs per profile are checked.
Once a finished result is read and is older than 24 hours, its run is still
available from [Scheduled tasks](scheduled-tasks.md).

Open a finished result and use the ordinary composer to ask a follow-up. The
original scheduled answer remains in its history. A failed reply retains the
draft and the server's explanation; Wing never creates a replacement chat or
changes the server's client identity to obtain permission.

Choosing a folder in Edit project and saving makes it the project's only folder association.
Chats in other folders leave that project's group, keeping their working folders
and messages. Choose the current folder again and save to remove leftover associations from
earlier edits. Name, color and icon edits leave the folder links unchanged. Failed cleanup keeps the editor open for retry.

Only saved Hermes projects appear as projects in Wing. Automatic folder groups
from Hermes, such as a group named `projects` for the profile's default folder,
are unassigned chats in Wing. Their chats remain visible; those generated groups
have no project editor or move destination.

To remove a chat from its project, open Move to project from its row actions or
tap the project in the conversation header. Tap the cross in Current project,
then confirm. Cancel keeps the assignment. Chats already in the default bucket
have no removal cross. A failed move keeps the picker open with an error and retry.
If the chat is still working, confirmation shows why it cannot move. Retry in
the same picker after the work finishes; admission uses the current chat state.
Choosing another project and tapping the removal cross use the same Move chat
confirmation, naming the destination and keeping messages and drafts.
Moving a saved chat prepares its Hermes execution policy automatically before
changing the folder; opening or sending a message in the chat first is unnecessary.

Project-only session reads follow Hermes's project cursor and merge pinned and
running shelf rows by saved identity. A failed or retired page cannot publish
rows into a different project. Session updates scoped to another profile leave
confirmed project grouping intact. A missed change notice refreshes the affected
profile when its membership is needed.

Chat-list read failures place the icon-only Retry inside the error notice. Reloads keep the existing header progress cue and disable repeated recovery while reading. Browser, pagination and focus-recovery suites drive that action through the production view.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/chat_browser_transport_test.dart test/profile_workspace_browser_test.dart test/profile_row_actions_test.dart
  flutter test --no-pub test/workspace_activity_filters_test.dart test/profile_recents_test.dart test/app_shell_navigation_test.dart
  flutter test --no-pub test/profile_recents_visibility_test.dart
  flutter test --no-pub test/profile_pagination_browser_test.dart test/profile_pagination_test.dart
  flutter test --no-pub test/chat_browser_data_test.dart test/chat_list_target_test.dart
  flutter test --no-pub test/project_picker_design_test.dart
  flutter test --no-pub test/server_files_repository_test.dart test/profile_project_management_test.dart test/profile_project_actions_test.dart test/project_folder_picker_test.dart test/project_icon_picker_test.dart
  ```

  Pagination checks count browser and startup Recents reads separately, keeping
  both bounded while preserving unique pinned rows.
  Startup ordering checks cover every initial snapshot and the production Chats
  route with another profile held, in both themes at normal and doubled text.
  Live-update checks preserve row stability after the initial read settles.
  The Inbox cases check independent profile results, the preserved catalog after
  a failed Inbox read, the exact run in Recents and its shared read receipt. An
  older list response cannot restore unread after a confirmed acknowledgement.
  The card cases in `test/workspace_activity_filters_test.dart` cover both themes
  at standard and doubled text size.
  `chat_browser_mutations_test.dart` asserts zero catalog requests for confirmed
  titles and global signals, title retention through an older held read and
  suspension, and fresh catalog authority over an opened chat's cached preview.
  The `opened chat metadata is local` cases in `chat_list_target_test.dart` open
  the conversation and return through Android Back in both themes at normal and
  doubled text size. They hold the normal entry read while checking that the
  confirmed title and project are already visible.

- **Android `journeys`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py journeys --output build/feature-verification/chat-browser
  ```

The Recents outage matrix covers simultaneous chat/bot/group refresh failures,
cached content, transport-only updates, no inline outage notice and successful recovery in both
themes at normal and doubled text size. Add `--dart-define=CAPTURE_RECENTS=true`
to the activity suite to capture its rendered states. The app-shell Recents route
checks also require one summary when both profiles fail to refresh.
The app-shell Recents route cases drive Retry through held failure and pull
refresh through held chat and group reads, then open a retained card during a
refresh. They check the header feedback, retry admission, recovery and departure
in both themes at normal and doubled text size (with reduced motion at doubled
size). The visibility suite drives pull refresh on short and empty lists and
checks that concurrent requests join the existing owner. The catalog suite also
checks that joining Retry upgrades an automatic refresh's failed reads without
starting another chat refresh. The bot scheduling suite
checks immediate failed-read retries while successful reads retain their cadence:

```sh
flutter test --no-pub test/bots_refresh_scheduling_test.dart
```

Use `--dart-define=CAPTURE_MENU=true` and
`--dart-define=CAPTURE_FONT_DIR=build/recents-review-fonts` with the app-shell suite
to capture the warning, Retry and held pull-refresh states. Supply
`Roboto-Regular.ttf` and `MaterialIcons-Regular.otf` in that ignored font directory.

Run `test/profile_recents_test.dart` with
`--dart-define=WING_PERF_INSTRUMENTATION=true` to enforce the unchanged-history
summary work budget. Its lifecycle checks also verify that paused connection
updates do not rebuild the catalog and background replies appear on resume.
Its project regression delivers a session-change event, holds and fails the
refresh, then confirms reassignment and removal; opening a chat must still
request fresh membership. The activity suite verifies that the rendered project
name/icon survives invalidation in both themes at normal and doubled text size.
The row-action suite checks that confirmed moves and removals update Recents
immediately, including chats that have never been opened.
The visibility suite starts on Chats and opens Recents through the drawer with
startup preparation held or completed. It checks cached cards, visible pending
feedback, no duplicate chat/group reads, deferred foreground admission, failure
recovery and no hidden polling. Add `--dart-define=CAPTURE_RECENTS_LOADING=true`
to capture the rendered Recents loading and settled states.

The creation-route host checks enter New project through its FAB and menu,
verify the profile default and generated location, save the proposed path, and
retain manual locations through name edits and delayed reads. They also cover
read failure/retry, cancellation, and the existing folder and edit journeys.
The native creation journey waits for the new project's row menu to become
reachable after keyboard dismissal before verifying edit and delete actions.

Removal checks use the production picker and confirmation, holding the default
folder read, saved-chat preparation, mutation snapshot and write separately. They cover cancellation,
read/write failure and retry, immediate membership cleanup, draft preservation,
and profile retirement. The design suite inspects the assigned card and
confirmation at normal and enlarged text in both themes.
The Chats overflow checks enter through the row's trailing action button and
verify that its inherited icon styling cannot fade the filled confirmation glyph.
The project-action suite also supplies an automatic root-folder group alongside
a saved project, verifies its chats remain unassigned in the browser and header,
and excludes the generated group from project actions and move destinations.

## Gotchas

New chats carry Wing's mobile client identity and installed version, including
ordinary, project, replacement and canonical Bot Chat creation. See the
[connection attribution checks](connections.md#gotchas). Existing chats retain
their server-owned creation metadata.

Bot chats are hidden from the ordinary list unless Show automated chats is enabled. A completed row mutation and a successful background refresh are separate observations. Move and delete use a fresh owner-issued revision and execution generation; a concurrent turn or edit can refuse the action without changing the row. Delete retires the runtime through the same stock owner transaction that removes its history, allows up to 60 seconds for server-side media cleanup before timing out, and explains uncertain/timed-out or busy deletes inline while keeping quarantine recovery available in Chats without repeating `DELETE`.
