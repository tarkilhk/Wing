# Inspect and supervise agent work

Open Activity during an answer, inspect tool results, answer a question or approval, and follow a child while the parent continues; retain delivered results afterward.

Feature ID: `chat-activity`.

## Sub-features

- `chat-activity.git-review` — Open Git review from Chat actions to discover
  server-reported local branches/worktrees. Choose a checkout, see its associated
  agent and goal, and inspect its changed files and all/staged diffs. Multiple
  agents sharing a checkout retain their separate attribution. Missing checkouts
  disappear on refresh; selecting one never guesses a path or runs a Git write.
- `chat-activity.display` — Customize how Activity renders on this phone under **App settings → Chat → Activity display**: choose **Curated** (default, readable tool summaries without the Raw details accordion), **Technical** (raw tool names and collapsible Raw details), or **Minimal** (compact summary rows), plus independent toggles for **Inline file diffs**, **Keep live thinking collapsed**, and **Step timestamps**.
- `chat-activity.inspect` — Follow current-turn work in the chronological **Focus Stage** (earlier phases on a quiet vertical rail with heading, tool count, duration, and running/failed pills; active phase in one softly raised Focus Card with a tappable 3-line reasoning preview and canonical `CompactActivityRow` tools flush inside, capping >3 earlier steps and >3 active completed tools while pinning running, failed, and open items). Live Activity also surfaces active goal progress (with in-place `goal.edit`, `+N` budget-exhausted continue, and one-tap stale-goal dismiss), host diagnostic wait notices (`status.update`, e.g. `Waiting for network`), running subagent counts, and server-reported worktree branches when present; settled turns fold into standard saved Activity (`Activity · N tools`), fold `>= 2` completed delegations into a compact `N tasks complete` disclosure, and flag failed connector tool rows with semantic `Outcome unknown` or `Not sent` pills; saved Activity surfaces agent counts, delegation group/token/warning summaries, and live subagent rows surface task index/count, nesting depth, and matched worktrees. Past Activity retains its labels and expandable reasoning details. Expand exact requests/results; late completion keeps its original position and incoming work retains open details (auto-expanding promoted past steps) and the reading anchor. Streaming phases retain fixed durations across reasoning boundaries and a live counter for the current phase.
- Background process completion receipts stay inside Activity’s Timeline, including batches and failures. Open Activity, then the compact Process update row to read its full update and exact command/result; no separate completion card interrupts the answer. Saved receipts have no live process controls.
- Live tools show supplied progress against their exact call identity. Progress disappears when the call settles or recovery starts; saved histories never replay a live counter.
- Active recurring work shows a next-wakeup countdown with compact days/hours for long delays and the exact scheduled time in its tooltip. Paused work, a pending response and work deferred by a goal do not show a countdown; an overdue deadline says Due now without implying execution began.
- `chat-activity.respond` — Answer the current question or approval. Live approvals in normal, bot and group chats share review content with notification review, covering command, folder/website access, network, paid-job (`spend`, once/deny only with upfront price/balance display and no shell syntax highlighting or command audit), and proactive scheduled-job (`schedule` / `schedule_edit`) approvals (rendering per-job selection checkboxes with `include` indices on allow, honoring server-provided `title` on any approval kind, and displaying structured field-by-field `edit_changes` diffs on routine edits). Approval cards use a framed Studio surface with a pinned header (queue badge and Copy, without an Eye button—tapping the command approval/audit card itself opens the full-height **Inspect command** sheet), compact single-row boundary pills with expandable provenance, syntax-highlighted monospace commands (`SourceCodeText`), and an icon-only `[ × ] [ ▾ ] [ ✓ ]` footer (primary Approve once paired with Reject and a scope overflow menu listing Session/Always with plain scope descriptions). Multi-line or long command approvals automatically run an asynchronous independent script audit (with intent-mismatch checking) via stock `llm.oneshot` while the card, raw command, and decision controls stay immediately operable, driving the shared header pulsating Wing, an accent `ChatWorkingBorder` travelling arc around the audit box, and reserved `StudioSkeletonLine` placeholders until settlement; short commands offer an on-demand Audit icon button (`StudioRefreshMorphButton`, morphing into the top-right `StudioLoadingSlot` on tap). While a live approval or question card is visible in the transcript, its bottom action bar stays anchored in view without duplicating a `Waiting for your approval` composer row; sending a message snaps back to latest and newly arrived approvals auto-reveal when not scrolled up into history. When scrolled up away from pending input, a floating 8 dp Studio chip (`TranscriptLatestButton`) over a soft bottom fade scrim adapts its label to the pending request (`Approval waiting`, `Question waiting`, `Password needed`, `Secret needed`, `Vault unlock needed`, `Confirm login save`, `Code needed`) with an amber dot, amber hairline, and downward arrow. Approval cards also surface non-local `runs_on`, sandbox `boundary` reachability (warning when unavailable), connector `effect` (action, real recipients, account, irreversibility, unreadable fields), and single-line `why`, and timed-out approvals with a `rule_proposal` retain a compact **Save rule for next time** (`approval.save_rule`) card. Commands show their exact text; folder and website server requests show the exact target, supplied access mode and risk. Allow for a folder or website lasts until the sandbox is switched off; saving a rule persists it. Those requests can include an optional denial reason. Missing or malformed targets cannot be allowed; completed request receipts remain under collapsed Activity. Clarify prompts display live `remaining_s` countdowns, send throttled `clarify.activity` heartbeats while selecting or typing so Hermes renews the wait timeout, surface an explicit dismissible notice when settled with `reason: 'timeout'`, and admit `restored: true` questions after gateway restarts. Native prompts stay bound to their turn, while server-request prompts retain their own reply identity. Reopening keeps all waiting native questions in order and a settled request cannot close a newer one. For guarded writes, inspect the path and signed lines. A partial preview omits changes. Expand **Original request** for the supplied command.
- `chat-activity.delegate` — Follow a child through its parent, including before its saved chat is known. Read the latest saved window and load older pages in Hermes display order. Refresh replaces the loaded depth together, retaining readable content on failure. Child and nested-child images, file previews, skill documents and attachments follow the currently returned child chat; preview, share and download use the main trace’s viewers and delivery flows. Refreshing matches finished tasks by delegation and position, even for identical goals. A status alone supplies no transcript, output or control.
- `chat-activity.processes` — Discover and follow background terminal commands in the optional Background tab above the composer. Read recent output, stop a running command or dismiss an exited row during its active response. Exited rows leave the dock when that response ends and do not return on later turns; running processes remain visible until they exit. Discovery happens on entering or returning to a visible connected chat once live transport recovery settles; relevant tool receipts and a five-second running-work refresh keep it current. Hidden, offline, disconnected or reconnecting chats and settled lists do not poll. Live-transport disconnects defer to connection recovery without raising a separate background-command alert and resume automatically after reconnect. Failed reads on a healthy connection retain the last rows and stop polling. Use the icon-only Retry inside the error notice; its progress ring remains visible until the read succeeds or fails.
- `chat-activity.remote-delegations` — Curate `delegate_async` calls in Activity (agent name, task preview, `follow_up_to`/`retry_id`, receipt status `Accepted`/`Outcome unknown`/`Rejected`, and `Request ID` in Raw details) and track active/uncertain/`needs_input`/failed remote delegations in the chat's **Background** drawer via `RemoteAgentsSession` (quiet 5s polling while visible & connected, halting on error with retained rows and Retry, clearing delivered `needs_input` rows once superseded by a follow-up).
- `chat-activity.tasks` — Follow the current task batch above the composer. Tap anywhere on a task row's header, including its text, status, padding or chevron, to expand or collapse it. The expanded body remains selectable and scrollable. Once every task is completed or cancelled and its response ends, read the batch in that response's Activity Tasks tab. Later rounds and replayed updates do not restore it to the composer.

## How to get to it (user POV)

For branch work, open **Chat actions → Git review**. Hermes reports the local
checkouts used by the conversation and its agents. When there is more than one,
use the **Choose branch** icon. It also offers the remaining checkout if the
previous selection disappears. Select a checkout to read its files; select a
file to read its diff. An empty report says that no local Git checkout is
reported; an arbitrary chat working directory is never used as a substitute.
Selection clears the previous file/diff and shows the shared header progress
until success or failure. Refresh retries a failed read. Back leaves the diff
first, then Git review, retiring any pending result. Unknown branch names do not
imply a PR, completion or merge state.

Open Activity from a conversation. Inspect tools, requests and saved results. During active work open the Subagents, Tasks or Background tab, inspect a child, and return while the parent continues.

Use [Alerts in Hermes health](health-alerts.md) to review failed automatic
background-command reads and subagent output updates. Readable content remains
available with its last-received context. Refresh in the affected view to retry.

Swipe up on a Subagents/Tasks/Background bar zone above the composer to open that
category at its compact height. Swipe upward again on the open bar or anywhere
in the drawer to maximize, or downward in the drawer to close. Diagonal swipes
follow their larger component: sideways switches pages,
vertical movement resizes or scrolls. At full height, rows scroll upward and back
down; continuing downward from their top closes the drawer. The small top handle
also toggles compact/expanded height on tap. Closing keeps the draft; reopening
by tap starts compact. Three categories share the same single bar; at enlarged text the strip scrolls horizontally and reveals the selected category. Background processes use the same bounded drawer, preserving the draft and composer position.

Subagent roster failures offer Retry inside the open drawer, with progress until the read settles. Goal and recurring-work read failures also have one contained Retry action; the healthy Refresh control returns after recovery. Child activity uses its header Refresh and contained read-error recovery; each failed read channel stops automatic attempts after three failures. The panel and production-route suites hold retries through failure and success and check repeat-tap admission.

## Driving it with Wing harnesses

Run `flutter test --no-pub -j 2 test/profile_subagents_test.dart test/saved_activity_test.dart test/profile_approval_queue_test.dart test/notification_approval_review_test.dart` for exact task outcomes and restored approval comparisons.

Git worktree owner and UI checks:

```sh
flutter test --no-pub test/git_review_test.dart test/git_review_screen_test.dart test/profile_references_test.dart test/studio_selection_test.dart
```

The production `v1-worktrees` suite in the
[existing-gateway recipe](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway)
requires real local terminal/delegation tools. It creates a uniquely owned local
repository and linked checkout, requires a child's real terminal receipt in
`session.worktrees`, selects that branch through Git review and reads its actual
changed-file diff. Separate chat/files manifests prove cleanup before the QA
profile can be removed.

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/profile_execution_activity_test.dart test/profile_live_execution_test.dart test/reply_duration_test.dart test/profile_live_work_route_test.dart test/profile_subagents_test.dart test/question_activity_projection_test.dart test/question_activity_test.dart test/approval_audit_test.dart test/gateway_approval_panel_test.dart test/notification_approval_review_test.dart test/profile_approval_queue_test.dart test/native_prompt_runtime_test.dart test/native_prompt_controller_test.dart
  ```

- **Live Focus Stage:** `profile_live_execution_test.dart` checks chronological past-rail + active Focus Card layout, clipped 3-line live reasoning preview and tap-to-expand during streaming/writing, open-tool preservation across phase promotion, late running/failed badges, >3 past-step and >3 active-tool overflow pinning, 0-tool/tool-only/writing/failed states, embedded flush `ActivityDetailsCard`, Minimal / Keep live thinking collapsed / Step timestamps preferences, joined saved/native receipts, 320 dp / 200% text + reduced motion, and folding into historical Activity on settlement. `conversation_routes_test.dart` and `profile_live_work_route_test.dart` exercise the actual normal/Bot routes, image results, history handoffs, drafts and the adjacent Background dock. Capture the latter with `--dart-define=CAPTURE_LIVE_WORK_DOCK=true` for both themes at 390 dp and 320 dp/200% text.

- **Child transcript and resources:** `flutter test --no-pub test/subagent_timeline_session_test.dart test/profile_subagent_panel_test.dart test/chat_inline_image_test.dart test/remote_files_client_test.dart test/resource_preview_owner_test.dart` checks bounded latest-window reconstruction, server order, compaction/message identity collisions, reset/failure retention, reading bookmarks and independent live replay. The production child sheet holds opening/refresh/retry in both themes at ordinary and 320 dp/200% text. Resource checks cover no available child, a changed child with the same file path, nested reads, and departure during image/share/save/skill work. Requests retain the returned child's profile/session and exact path. These are host fixtures; native export behavior has the [output viewer recipes](outputs-and-viewers.md).

  The child commits an immutable saved window only after every page in the
  requested depth has passed its cursor and child-identity checks.

  The focused Android child/parent journey keeps the parent's draft and stream while opening held child/nested reads, refreshing rewritten history and viewing the child's file:

  ```sh
  python3 scripts/test_journeys.py --case 'completed child stays in current work while the parent streams' --capture-frames --output build/feature-verification/child-transcript
  ```

- **Task handoff across chat surfaces:** the production conversation route checks four completed tasks through streaming, held history, the original saved Activity Tasks tab, draft retention and three later rounds in both themes at normal/enlarged text. The owner suites also cover child completion, cancelled tasks, hydration and unfinished work retained after a response.

  `flutter test --no-pub test/profile_todo_icons_test.dart` checks whole-row task
  toggles, keyboard activation, scroll gesture admission, independent status
  semantics, selection and ID-bound expansion in both themes at ordinary and
  enlarged text. Its dock case checks selection without moving the composer.

  ```sh
  flutter test --no-pub test/profile_live_work_route_test.dart test/profile_execution_activity_test.dart test/subagent_timeline_session_test.dart test/saved_activity_test.dart
  ```

- **Saved completion placement:** `flutter test --no-pub test/internal_message_visibility_test.dart test/profile_transcript_test.dart test/profile_live_execution_test.dart` checks saved/live-adjacent grouping, retained identities, batches/failures, and opening process details through the conversation Activity in both themes at normal and enlarged text. The phone matrix compares the process row with its neighboring command row: equal compact height, aligned icons/text, matching typography and no inter-row gap. The live suite checks completion/watch/failure/batch/body-less details and exact-output Copy.

- **Background process discovery and live updates:** the owner tests exercise empty-list discovery, coalesced receipts and held reads, unchanged snapshots, route departure/resume, runtime replacement, failures and recovery. Lifetime regressions cover old idle registry entries, completion/error, late reads, later turns and processes that outlive their parent. The production-route matrix opens Background without preloading rows, follows output and uses Stop/Dismiss beside Tasks/Subagents at 390 dp and 320 dp/200% text, both themes, including keyboard and held/failed reads. It checks a contained 48 dp Retry target, full-width enlarged error copy and no stale-data heading for empty failures, then taps Retry directly and checks immediate pending feedback, duplicate-tap suppression, repeated failure and recovery, empty-list recovery, and departure during a held retry. Enlarged-text cases also enable reduced motion.

  ```sh
  flutter test --no-pub test/profile_background_work_test.dart test/profile_background_work_panel_test.dart test/profile_live_work_route_test.dart
  ```

  `profile_background_work_test.dart` checks that a failed automatic read on a
  healthy live connection retains the process rows and reports the
  **Background commands unavailable** incident for the exact chat, that live
  WebSocket disconnects raise no separate background-command alert and refresh
  automatically after reconnect, and that switching away to another chat clears
  the previous chat's watch alert while hiding the route retains it for
  inspection.
  `subagent_timeline_session_test.dart` checks that a successful live replay
  cannot clear an unresolved saved-history failure.

- **Drawer gestures:** the shared dock and production conversation route exercise
  upward expansion and downward dismissal for both categories, fixed composer
  geometry and compact reopening. The dock suite also checks slow dragging,
  short flicks, cancellation, both bar zones, dominant diagonal direction and
  row scrolling/dismissal handoff in both themes at ordinary and enlarged text.
  The first upward swipe opens compact, matching tap height even for short
  single-category content; the next upward swipe maximizes.

  ```sh
  flutter test --no-pub test/profile_live_work_dock_test.dart test/profile_live_work_route_test.dart
  ```

- **Production Android processes:** after explicit approval for one temporary
  QA chat, bounded print-only jobs, a short subagent and model usage, run the
  existing live runner against the canonical gateway (not standalone Dashboard):

  ```sh
  python3 scripts/test_existing_hermes_next.py --suite processes --url "$WING_HERMES_URL" --login-file "$WING_HERMES_LOGIN_FILE" --output build/feature-verification/background-processes-prod
  ```

  This owns its emulator and temporary chats. Its compact-activity case sends three
sequential bounded print-only commands through the real composer, requires actual
readable reasoning, checks chronological Focus Card and past-rail placement and
the active reasoning header, retains open details and an unsent draft across
incoming work, and verifies the saved final answer. The process case checks discovery,
  changing output, Tasks/Subagents/Background together, native keyboard/draft
  retention, natural exit, Stop with backend readback and automatic retirement after the parent response ends. Manual Dismiss during an active response is covered by the focused panel suite. Require its
  named verdict and confirmed owned-chat cleanup; no existing chat or profile
  setting is changed. Captures and source/backend identities remain in the output.

- **Android `journeys`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py journeys --output build/feature-verification/chat-activity
  ```

Secure-input Activity records contain prompt metadata only. A matching timeout
shows Expired; a submitted response shows Answered only after the canonical owner
resolves it. The [secure-input transport recipe](chat-inputs.md#driving-it-with-wing-harnesses)
covers this handoff and keeps credential values out of Activity.

For real-backend Android verification, use the focused `additions` suite in the
[existing production gateway recipe](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway).
It requires isolated QA mutations and the stated provider prerequisites.

## Gotchas

Saved chat history can include a bounded tool output. Open that tool in Activity
and use the **Load full output** icon to fetch its exact saved result. The control
shows progress, then opens the result or offers Retry. Copy and resource actions
appear with the complete result.

Child refresh rebuilds at most the number of pages already loaded; it does not
crawl an expanding archive to retain an old message. If an automatic refresh
would remove the current reading point, Wing keeps the displayed window and
reports newer activity. Refresh or Latest resumes publication. Explicit Refresh
keeps a surviving reading point; if it has left the bounded window, Wing shows
Latest and says so. A failed or changed multi-page read keeps the whole previous
window and its child resource binding. Unavailable saved history is distinct
from an available empty history; independently received live work remains.

When a child turn is refused, its identified partial reply and live tool display
retire while saved history supplies the refused prompt and explanation. A failed
history read never turns the refusal text into a successful child answer. See the
[conversation refusal checks](conversation.md#gotchas).
Successful latest history removes rewound saved partial rows and ends refusal
polling; a successor turn keeps its own stream and activity during that read.

Progress with no supplied total or percentage stays a received value/message;
Wing does not estimate completion. `gateway_activity_test.dart` and
`profile_tool_call_test.dart` cover exact-call updates, terminal/replay fences,
phone-width wrapping and countdown lifecycle. The Android roadmap journey
“live tool progress and plan recovery use the production conversation” exercises
the production Activity and recovery controls.

Streaming durations start at the preceding user message or Reasoning block; native reasoning boundaries use their first receipt time on the phone. Missing or reversed timestamps omit the interval. Historical results have no live controls. Completed children remain current only while their parent turn is active. Task batches with unfinished work remain current after a response; fully settled batches retire when their response ends, before history finishes loading. A request must belong to the displayed chat.

Tasks are plan items, while Background contains terminal processes and, in canonical Bot Chats, [teammate deliveries](bots.md#teammate-delivery-verification). An exited process remains in the dock only during the response in which its completion was observed. When that response ends, Background hides finished rows and disappears if no running work or teammate status remains. Opening an idle chat does not restore old exited registry entries; saved receipts remain in Activity. Automatic refreshes stay quiet; selecting Background shows a pending cue through its read. Stop uses the exact session-owned process and requires a server acknowledgement.

Failed Steer, Interrupt and Stop actions show local recovery beside their
original controls. Steering keeps the unsent guidance and remains usable with
the keyboard open. `test/profile_subagent_panel_test.dart` and
`test/profile_background_work_panel_test.dart` exercise these failures and
retries in both themes and enlarged text. Recorded completion status stays
inside its Activity result.
