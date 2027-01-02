# Read and search conversation history

Open saved or streaming history, search older messages, page through a long conversation and return to the previous reading position.

Feature ID: `conversation`.

## Sub-features

- `conversation.interactive-answers` — Check card setup for your profile in [Wing plugin settings](app-preferences-backup.md). In a private Wing chat, Hermes can present native A2UI v1.0 interactive cards and forms (choices, text/number inputs, checkboxes, sliders, date/time pickers, layout/media, and action buttons with Wing plugin 0.6.0+ and Wing 1.6.0+, while remaining compatible with v1 choice-only cards). Fill or select your answers and tap the card's send icon or submit button. The card shows delivery progress, validation or retry errors, and confirmation. Reopening restores confirmed answers. Display-only cards omit the send footer.

- `conversation.read` — Reconcile live and saved messages. Steering becomes a normal user bubble when it appears in saved history, including on reopen and cached reading; see the [steering recipe](chat-inputs.md#gotchas). Saved history opens independently of runtime attachment; an attachment refusal keeps messages and drafts visible, with Retry to enable sending. When a reply inside an open non-Inbox scheduled-job chat completes with `continued_session_id`, Wing follows the forked conversation on the same profile only while that exact job chat remains active and visible (never hijacking navigation if the user moved elsewhere).
  Wing retries temporary reopen failures while the conversation remains visible.
  Refresh workspace can finish while a reply updates the chat list, with the
  transcript and draft still in place.
  A known project's name and icon remain in the conversation header during
  reopening, offline reading and failed workspace refreshes. An incomplete
  membership read retains that project; confirmed reassignment or removal
  replaces it.
- Normal chats, canonical Bot Chats and group discussions share the conversation frame and reading layout. Passive Recents cards use the same frame and composer presentation.
- `@url:` directives authored in Desktop or typed directly (backtick-, double-, or single-quoted, or bare tokens outside fenced/inline code) render as compact inline link chips in user message bubbles with a clean host/path label and full-URL tooltip, while Copy/Edit/Replay retain the authored text. Tapping opens valid `http`/`https` links via the preferred web-link destination with header loading feedback; long-pressing offers **Copy URL** (unwrapped) and explicit open actions.
- Automated updates stored by Hermes as `user` + `internal_notification` appear as assistant messages, including formatted content, Copy and the assistant identity in Find. Their stored role stays unchanged; these updates are not editable human prompts or regeneratable answers.
- `conversation.reading-mode` — Use a table’s full-screen icon to hide the composer and portrait context row without leaving the conversation. The same icon or Android Back restores it; drafts remain intact. Landscape puts title and scope in one header row.
- `conversation.email-draft` — Enable the Wing plugin and grant its conversation-card capability in the selected Hermes profile. Ask Hermes to draft an email. The native **Email draft** card appears after the turn and shows To, optional Cc/Bcc, subject and full body. Tap **Open in email app** to choose a composer with those exact fields. Sending and final edits happen there. Old cards keep their original version after revisions. A failed draft read offers Retry.
- `conversation.remote-reports` — Signed A2A `a2a-async-<uuid>` reports delivered into a chat (including batched rows from Hermes queue batching) render in Wing's floating-avatar bot-message bubble design with a persistent remote badge: collapsed by default for `Completed` (so they do not duplicate Hermes's summary below), compact with a 1–2 line inline preview for `Needs input` and `Failed`, and expandable to inspect rendered Markdown `summary`, `Evidence`, `Question`, and `Request ID` with icon-only Follow-up (`follow_up_to` via Wing-owned draft context in the quote-reply bar) and Copy actions. Remote reports never show Edit/Restore controls or leak raw JSON boilerplate into Chats/Recents previews, Find, Export, Timeline rail, or duplicate unread badges.
- `conversation.search` — Find and open older content.
- Async delegation completion flags keep model-facing wake text out of conversation bubbles and Find. Useful completion results remain in Activity and searchable; quoted examples stay readable.
- `conversation.position` — Page and return without losing reading position. Leaving for another thread or app keeps the current reading location, including at Latest. After sending and leaving before the reply, return to the sent message and the beginning of the reply. Opening a popup or changing a chat's decoration keeps the current viewport without starting another history restoration.
- `conversation.timeline-rail` — Scrub or tap the right-edge horizontal-tick timeline rail across normal chats, Bot Chats, group discussions and child runs to jump directly between turns. The rail fades quietly when idle, wakes while scrolling or dragging, highlights visible turns, shows a floating turn preview while dragging, and uses stock `/api/sessions/{id}/timeline` and `/api/sessions/{id}/messages/around` to jump directly into older archived and pre-compaction chat history with **Back to latest** while preserving live reading and drafts. On scrollable transcripts with fewer than two indexed turns (such as a single prompt with a long reply), the same right-edge horizontal-tick rail falls back to uniform scroll-position ticks without attaching to user messages or showing a turn preview card.
- Child activity uses this same reading viewport. Its bounded saved window preserves a surviving reading point; automatic replacement waits when that point would disappear. Explicit Refresh can return to Latest. See [child reading and recovery](chat-activity.md#gotchas).
- `conversation.recovery` — Read the structured reason for a failed turn, inspect its details and use a supplied model or provider recovery action. When Hermes blocks a turn over connected-app data, the error explains which kind of model the chat requires and how to recover. Selecting a model preserves the draft and never resends the failed turn.
- `conversation.context` — Tap the composer context ring to inspect occupancy and separately reported prompt-cache timing. Opening and Retry show local progress; failed reads retain the previous report. The popover preserves the draft and keyboard and closes when leaving the chat. See [cache details and their focused recipe](model-selection.md#driving-it-with-wing-harnesses).
- `conversation.export` — Open **Chat actions → Export chat** to save or share the captured conversation as Markdown (`.md`) or Plain text (`.txt`), with an optional toggle for compact tool summaries (off by default). Automatically excludes hidden/model-only rows, private/secret prompts, approval tokens, auth headers, credentials, and unsent drafts. If the chat changes while Export is open, use the inline Refresh button to reload the latest messages and metadata without losing your chosen format or tool-summary setting.
- `conversation.git-review` — Open Git review from Chat actions to discover the conversation’s stock-reported local checkouts. Read changed files, All changes (working tree versus HEAD) and Staged (index versus HEAD), then copy an exact changed-line or hunk reference.
- `conversation.delete` — Open **Chat actions → Delete** (separated below **Refresh workspace** with a red bin icon) to permanently delete the current chat after confirmation. The confirmation dialog stays mounted with inline progress and locks dismissal until settlement, shows inline recovery on failure, and returns to the prior list/origin once deleted. Fresh unsubmitted chats without a durable server row yet are retired cleanly after confirming their absence.

Refused prompts remain readable with their explanation in a distinct passive
block. They retain their saved identity through Find, reopening and offline
reading, with no Copy, Edit, Restore or replay action. A live refusal removes its
matching partial answer before history loads; newer drafts remain intact.

## How to get to it (user POV)

Open a chat from Chats, Bots, Recents, a notification or a [teammate delivery](bots.md#teammate-delivery-verification) in Background. Teammate entry resolves the exact existing Bot Chat on the same instance and shows the destination while loading. Read older messages, choose Find in chat from its menu, open a result, then return to your reading position or Latest.
An item's **Go to message** action uses the same focused reading view and labels
it **Source message**. See [Chat items](outputs-and-viewers.md#how-to-get-to-it-user-pov).

Opening a reply notification positions the beginning of its answer in view,
even when the answer spans several screens. This explicit destination takes
precedence over the remembered reading position.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/profile_history_search_test.dart test/conversation_routes_test.dart test/conversation_reading_position_test.dart test/conversation_assembly_test.dart test/profile_row_actions_test.dart test/connection_diagnostics_test.dart test/transcript_timeline_rail_test.dart test/user_url_directive_test.dart
  ```

  Conversation project retention and recovery use:

  ```sh
  flutter test --no-pub test/profile_workspace_browser_test.dart --name 'conversation keeps known project|chat project appearance'
  flutter test --no-pub test/profile_recents_test.dart --plain-name 'incomplete project membership keeps the known conversation project'
  flutter test --no-pub test/profile_focus_recovery_test.dart --plain-name 'Refresh workspace survives a reply completing during refresh'
  flutter test --no-pub test/profile_workspace_controller_test.dart --plain-name 'retained reading retries a temporary resume refusal'
  ```

  The header tests hold reopening and drive Refresh workspace through held
  project reads, failure and retry in both themes at normal and doubled text.
  A reply completing during Refresh workspace leaves its answer visible and
  lets the refresh finish with the updated chat list. A temporary resume
  refusal keeps reading and the draft available until sending is restored.
  The membership test also verifies that a later confirmed removal clears the
  earlier lookup failure and displays Unassigned.

  `flutter test --no-pub test/turn_failure_test.dart` checks the connected-app
  refusal card in both themes at normal and doubled text size. A resumed
  failure explains the model requirement and offers model selection or
  upgrade guidance according to the server’s free-model flag.

  Internal-message visibility, saved-history refresh, Find and unchanged raw
  history identities are covered by:

  ```sh
  flutter test --no-pub test/internal_message_visibility_test.dart
  flutter test --no-pub test/profile_composer_actions_test.dart --plain-name 'automation start preserves'
  ```

  The internal-notification cases exercise the real conversation route in both
  themes at normal and doubled text size, history refresh, exact source copying,
  Find identity, cached-row projection and unchanged stored roles/action rights.
  `message_timestamp_test.dart` also covers notification layout in Bot Chats.

  `flutter test --no-pub test/profile_saved_history_test.dart test/large_chat_outputs_test.dart`
  checks that an older Find page follows the accepted cursor when a reply
  arrives during the visit. A result opens its captured saved window. Switching
  the chat or retiring its history prevents that result from opening a reader.

  The reading-position suite covers thread departure, covered conversations,
  app return and local prompts becoming saved history. The row-action suite
  opens a saved answer without an extra swipe, holds its read receipt, then
  checks the cleared unread state through Chats and Recents in both themes
  at normal and doubled text size. A prepared answer body line must be visible;
  an avatar, message actions or a clipped leading sliver alone leaves it unread.
  The reading-position suite covers that boundary before Latest reveals the body.
  `test/unread_runtime_repro_test.dart` replays
  a refused or held live attachment, checks the visible answer and exactly one
  fenced read receipt, then enters Chats and Recents through their real controls.
  Its Android wrapper runs the same contract on an owned API36 emulator:

  ```sh
  flutter test --no-pub test/unread_runtime_repro_test.dart
  flutter test --no-pub --no-uninstall -d <owned-api36-emulator> integration_test/unread_runtime_native_test.dart
  ```

  Reopened chats follow Hermes's saved-history cursor when a swipe reaches the
  start of a short loaded page. An answer arriving during that read keeps the
  older rows adjacent to the existing window. A failed request retains the
  visible history and retries its captured cursor. A staged revision drops the
  previous window's cursor. Rolling back to that window restores its cursor.
  The saved tool-output cases open an Activity row, verify that a partial result
  cannot be copied, reject a response from the wrong profile, and observe the
  held retry before showing the exact saved output.
  Later replies stay available below the remembered reading position. The
  paging cases hold the read, complete it and continue scrolling into the
  newly loaded replies. For the real Send control
  and rendered reply beginning in both themes at normal and enlarged text:

  ```sh
  flutter test --no-pub test/profile_composer_actions_test.dart --plain-name 'Send then app return'
  ```

- **Android `journeys`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py journeys --output build/feature-verification/conversation
  ```

- **Android `transcript-expansion`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py transcript-expansion --output build/feature-verification/conversation
  ```

- **Recents stack:** pinch to open the stack, flick to browse, and tap a moving
  card to open that exact conversation. The host replay distinguishes delayed
  touch delivery from holding a finger still before release. Android verifies
  that a single native flick coasts through several visible choices.

  ```sh
  flutter test --no-pub test/recent_conversation_switcher_test.dart --name 'stack release uses touch time|quick stack flick'
  python3 scripts/test_nightly_native.py recents-momentum --output build/feature-verification/recents-momentum
  ```

Use [Chat items](outputs-and-viewers.md) to recover one file without rewinding the chat. After reconnect, refresh Subagents to settle exact tasks in [Activity](chat-activity.md).

### Read-only saved-chat contract on an existing server

With authorized diagnostic access, supply the gateway Webapp base URL, a private
username/password JSON file and a profile containing saved messages:

```sh
# The read-only probe was retired from the routine test tree. Run it against the current app.
mkdir -p build/wing-review
git show c3b1470ea08cc2d06dabfbf787cd7c8b710b2b67:test/existing_backend_readonly_live_test.dart |
  sed "s|import 'support/|import '../../test/support/|" > build/wing-review/reopen_test.dart
WING_HERMES_URL='https://<gateway-webapp-host>' WING_HERMES_LOGIN_FILE=/path/to/private-login.json WING_HERMES_PROFILE='<profile>' flutter test --no-pub -j 2 build/wing-review/reopen_test.dart --name 'existing saved chats|existing gateway authenticates|existing server authenticates'
```

The named `existing saved chats reopen with canonical authority and readable
history` case reads up to three nonempty chats through production
`ProfileGateway`, mounts each over a fresh authenticated socket, accepts its
canonical authority and reads saved history twice. Empty seed data fails. The
suite reports the running backend commit and reopened count without printing
transcripts or credentials. It does not send messages, acknowledge reading,
change settings or update Hermes. This proves the deployed read contract;
Android navigation and composer behavior remain separate journey checks.
The gateway case also requires `session_authority == true` in the `gateway.ready` event payload.
Stock standalone Dashboard can pass login and ping while serving a different
session API; a current version or accepted subprotocol does not establish
canonical session support.

To check one reported conversation through the production workspace controller,
add `WING_HERMES_SESSION='<saved-session-id>'` to those environment variables and
replace the name filter with `--plain-name 'requested saved conversation is readable independently of attachment'`. It requires nonempty saved
history before attachment completes, then reports whether canonical attachment
succeeded or a visible attachment failure remains. This targeted case establishes
readability, not permission to force takeover or proof of message submission.

Both sides of live voice appear as local chat entries labelled “Not saved to Hermes”.
They survive call ending, history refresh and chat switching while Wing runs;
they have Copy but no saved-message edit, restore or regenerate actions. They
are not included in server history search or Hermes memory.

A live voice call captures its original conversation. Browsing another chat does not retarget it. Voice delegates through the canonical queue/steering/stop owner; ending voice releases its retention lease without interrupting work. See [voice](voice.md).

The real delegated-child case in the [production gateway recipe](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway)
also verifies that the parent's background completion settles into saved history
without a manual refresh. Controller regressions replay canonical running
observations independently of approval-request inventory.

## Gotchas

New chats carry Wing's mobile client identity and installed version, including
ordinary, project, replacement and canonical Bot Chat creation. See the
[connection attribution checks](connections.md#gotchas). Existing chats retain
their server-owned creation metadata.

Find's pinned Search result header scrolls within its available height when a
closing keyboard briefly leaves less space than the header needs. Back to latest
keeps its full touch target. `profile_composer_actions_test.dart` exercises this
return path with ordinary and refused rows at native density and keyboard size;
`profile_transcript_test.dart` retains normal and 84dp pinned-header checks.

A received content refusal keeps the failed-turn and queue state, but uses the
specific Message refused status. Its inline explanation replaces the generic
failure-recovery card and does not offer provider/model settings. If a refusal
notification still awaits a visibility receipt, a passive status notice keeps
that exact target reachable until read; an earlier assistant cannot clear it.
Reopening the same idle runtime retains its received failure and explanation
together, even when resume omits inflight data. Starting another turn or replacing
the runtime clears those facts; saved refusal rows never recreate live authority.
An idle resume with a greater known execution generation also retires the old
failure; it does not claim that unseen later turn succeeded.

Hermes retains a refused prompt for display while excluding its turn from model
context. Wing shows the supplied saved explanation and never resends that row.
If live input identity is unavailable, Wing preserves the unidentifiable prompt
until authoritative history arrives while retiring identified partial output.

```sh
flutter test --no-pub test/reading_snapshot_message_test.dart test/reply_segment_identity_test.dart test/workspace_reading_snapshot_test.dart test/subagent_timeline_session_test.dart
flutter test --no-pub test/profile_composer_actions_test.dart --name 'refus'
python3 scripts/test_journeys.py --case 'refused turns retain their text through settlement and reopening' --capture-frames --output build/feature-verification/refused-turns
```

The Android case uses Send, holds completion history, checks the distinct refusal
and retained draft, searches its original text and reopens the saved row. It
captures both themes at normal and enlarged text. Host cases additionally cover
failed history, offline owner recreation, identical text on separate admissions,
late completion and passive child replay. These fixtures do not invoke a provider
safety filter or mutate a deployed backend.


Streamed replies use Hermes turn, segment and UTF-16 offset identities. Replayed
segments appear once; identical words in different segments remain separate.
A partial reply retained across reconnect or process restoration belongs to its
execution admission, including an unknown execution. A queued successor cannot
keep an earlier reply alive. A successful saved-history read retires settled
local rows; a failed read preserves them. Command and review notices keep their
place between retained reply segments, including segments with identical text.

```sh
flutter test --no-pub test/reply_segment_identity_test.dart test/reading_snapshot_message_test.dart test/workspace_reading_snapshot_test.dart
```


When Hermes cannot confirm chat ownership, Wing shows the saved messages and
keeps the draft. Sending remains unavailable until normal attachment succeeds.
If the chat is open in another app, close it there, then use Retry. The refusal
alone does not prove another app holds it; Hermes can also fail to verify its
ownership records. Wing does not force ownership away from another process.
Retry shows the pulsating Wing in the header while messages stay usable.
Temporary connection failures and resume snapshots superseded by newer live
updates recover automatically, retaining messages and drafts. Retries continue
with delays capped at 30 seconds; permanent ownership refusal still requires the
recovery described above. See the [connection recovery recipe](connections.md).
Clients sharing a chat must use the same canonical gateway. A standalone
Dashboard on the same machine can hold an independent runtime over the same
saved transcript; sharing the host or database does not establish shared access.
The host recovery recipe exercises the real Recents control, readable history
during held attachment, refused sending, retained drafts and successful retry
in both themes at normal and enlarged text sizes:

```sh
flutter test --no-pub test/recent_conversation_switcher_test.dart --name 'Recents tap enters chat before held resume and history.*coordination'
```

`flutter test --no-pub test/canonical_session_protocol_test.dart` covers a
rejected resume snapshot followed by valid updates, and recovery when a replay
gap requires a replacement snapshot. Rejected data leaves the last accepted
conversation authority intact.

Git review opens from Chat actions and discovers the local checkouts actually
reported by `session.worktrees`. It never treats an arbitrary chat directory,
including an SSH, Modal or container path, as a host checkout. An empty report
says no local Git checkout is reported; a checkout with no changed files has a
separate empty state. This view uses read-only stock endpoints and does not
stage, revert, commit or push. See [Git review](chat-activity.md) for branch
selection, attribution and read recovery.

Run `flutter test --no-pub test/profile_combined_activity_test.dart --plain-name 'shared chat menu and screen'`
to check the real Chat actions route with an unknown or SSH namespace, empty
stock discovery without Git HTTP reads, and current conversation ownership
captured when selecting the action. `git_review_test.dart` and
`git_review_screen_test.dart` cover reported checkout selection, late replies,
comparisons, copy references, pending feedback and recovery.

Seeing the latest saved answer in the active conversation marks the chat read, including after opening, returning or tapping Latest. This also applies while live attachment is pending or refused; readable saved history does not require a live runtime to acknowledge shared read status. Older-history and passive previews do not acknowledge an unseen latest answer. Saved reading positions last until Wing restarts. Long-history host tests cover paging beyond the small Android fixture.
Pending-input navigation stays outside the form: below it at normal height,
or in a separate side gutter on short keyboard-open screens. The form and
composer retain scrollable access to their full action targets.

After reopening, use **Input needed** to reach a new question while preserving
the reading point until that action. Bot and Recents regressions verify visible
messages rather than raw scroll offsets, because restoring around a saved row
changes the scroll origin. The shared `settleTranscript` test helper waits for
rendered history restoration and real Markdown workers; advancing only the test
clock cannot complete worker I/O.

```sh
flutter test --no-pub test/bots_view_test.dart test/bot_group_view_test.dart test/recent_conversation_switcher_test.dart test/saved_message_actions_test.dart test/profile_conversation_ui_test.dart
```

Automatic read-acknowledgement failures are logged in the phone's diagnostics
without a conversation warning. Failed acknowledgement still leaves the chat
unread for retry; explicit Mark as read actions retain their failure feedback.
The row-action viewport regression checks rejection, diagnostic output and later
successful acknowledgement in both themes at normal and enlarged text sizes.

### Structured email draft verification

```sh
flutter test --no-pub test/email_draft_test.dart test/profile_conversation_ui_test.dart test/selection_viewport_test.dart
```

The production transcript receives the native Hermes card once per draft version,
keeps it through an older history read, and adopts the matching saved row when
it arrives. Only a valid Wing directive can open a draft. The card checks exact
version references, complete long Unicode payloads, waiting reads and chooser
feedback, retry, missing email apps, profile replacement and departure. Historical
Markdown card references still resolve their exact versions. Phone layouts cover
light/dark themes and enlarged text.
Subject and body selection use the shared viewport owner so hidden selection
handles cannot escape the conversation's visible reading area.
The chooser payload is a platform-channel fixture. Third-party composer handling
requires a device with an email app. Native cards require Wing plugin 0.4.0, the
`conversation.cards` grant and stock Hermes's in-process gateway plugin execution
in that profile. Email drafts work independently of the voice provider.

Replies to voice-submitted Hermes work are folded under “Hermes task details”
while the original chat reading is retained. Expand to inspect the native result
and its saved actions. GPT-Live’s spoken reply stays directly readable as a local
voice entry. Correlation uses native IDs, never matching prose.

### Interactive answer verification

Run the focused Flutter test for incomplete selections, v1/v2 A2UI components (text/number fields, checkboxes, sliders, date/time pickers, chips/filterable pickers, buttons, display-only layouts), validation recovery, and an uncertain receipt.
The reading test checks that opening a menu preserves the mounted transcript and draft.
The Android test renders the same catalog with Wing's native selection controls.

```sh
flutter test --no-pub test/interactive_answer_test.dart test/phone_reading_test.dart
flutter test --no-pub -d EMULATOR integration_test/interactive_answer_android_test.dart
```

The production evaluation uses five independent private chats for a factual
question, a recommendation, an explicit request for prose and two decisions.
It checks stored card counts, taps the displayed options, reads the recorded
A2UI event and checks the next Hermes reply. It requires permission to install
the pinned plugin candidate, use the configured model and post conversation
cards in the disposable profile.

```sh
python3 scripts/test_existing_hermes_next.py --url http://GATEWAY:PORT --login-file /private/login.json --suite a2ui --plugin-ref FULL_COMMIT_SHA --output build/feature-verification/prod-a2ui-UNIQUE
```
