# Chat with bots and coordinate discussions

Find a bot across saved instances, open its chat or group discussion, manage its identity, and view its desktop; take control only after ownership is confirmed, then hand it back.

Feature ID: `bots`.

## Sub-features

- `bots.chat` — Open the exact bot conversation. Registry lookup follows the root title and opens the current compression tip. First open creates the named hidden Bot Chat atomically; reopening or recovering a lost acknowledgement adopts the confirmed server conversation. Status covers visible chats in that profile. Waiting for input takes priority over working. A failed status read leaves that bot unknown unless its worker has a fresh heartbeat.
- `bots.groups` — Read and manage a hosted discussion with the same conversation frame, hamburger navigation header on mobile (or inline wide two-pane detail pane), responsive composer, reading mode, inline Recents card switching and approval review as other chats. Exact member activity distinguishes queued, running and stopping work; a working room does not mark every member active.
- Group options → Edit members changes local seats in an existing idle room without creating another group. Existing remote seats stay in place. The form retains its captured revision and draft after refusal; an uncertain save retries the same event and membership. The gateway enforces eligibility, the two-to-six-member range and retaining the current lead. Earlier replies and your composer draft remain in the same room.
- Each member reply can show its own Activity disclosure with the gateway's bounded tool names, reported failures and optional durations. Omitted-call counts remain explicit. These summaries contain no private arguments, results or worker transcripts, and remain readable after reopening.
- Discussion composers keep the [shared message-box identity](chat-inputs.md): attachments at the left, dictation in the field and Send/Stop at the right. Recents preserves those positions while remaining passive.
- New group chooses an immutable host and two to six eligible bots across saved instances. Local eligibility and each peer’s installation, profile and advertised RoomLink capability are rechecked before the first write. Changed access retains the editable draft. Uncertain creation retries the original room and roster; partial peer joins keep that room and offer per-member Retry with visible progress. Wing uses already configured endpoints. Picture saving rechecks the created room and refuses an ended room without recreating it.
- Member identity follows the exact installation and profile, including avatars, mentions, direct chat and settings. Access renewal runs while the room is open; Send journals its draft before a bounded renewal wait and Stop fences that waiting send. Confirmed Disband retires the room; missing or mismatched confirmation retains recovery.
- Reply to message keeps the selected discussion thread and mentions a member author. The composer shows the selected message and an icon-only Cancel reply action. Selection survives reopening and uncertain-send retries; cancelling before Send starts a new discussion.
- Failed group work offers Retry for the exact member/task attempt. Retry preserves unrelated work and your draft; it does not stop the room or create a continuation message.
- An unknown local attempt offers Discard when Hermes advertises it. Confirmation explains that the outcome remains unknown: discarding does not undo side effects or stop a process. The action names the exact member, task and execution generation.
- Group options → Shared settings edits the room purpose (500 characters), shared notes (4 KB UTF-8), and routing. Everyone gives each member a turn; Lead lets a selected member choose recipients; Auto makes an additional model call and falls back to everyone if selection fails. Changes apply to new discussions. Save retains rejected drafts and confirms the durable room context before closing.
- Bounded discussions offer an icon-only Continue for that discussion's saved event, within the server's extension limit. New messages use their own discussion thread. A stopped, superseded or exhausted discussion cannot continue. Stop remains available from the menu during Send and awaits its durable room fence. A Stop that was never sent or was definitively refused does not block a discussion that later reaches its limit; an uncertain Stop remains fenced until confirmed.
- Current member status includes the server-reported tool. Group options → Member activity shows compact avatar/name rows with explicit status, the current tool, quiet reported start/last activity times and expandable exact thread/round details. Polling does not refresh those timestamps or imply that a quiet bot has stalled.
- Groups whose members are all on the host use the same floating attachment tray and hold-and-slide shortcuts as normal chats for Photo library (photos and videos), Camera and Files, and groups appear as destinations in Android share review. Tap a recent item to add it to the group draft. Hold one for multi-select and confirm with the checkmark. Both paths save the selection before the discussion closes. Mixed-instance groups accept text only: new file staging and new manifest sends are refused, editable restored files stay removable, and already-dispatched uncertain files retain exact Retry. Text-only Android shares remain supported. Review the draft before Send. Preparation shows the shared pending attachment strip; Send waits until all selected files finish. Group messages allow up to eight attachments, 15 MB each and 25 MB total. Received images retain the shared viewer and files have an icon-only Download action. A cancelled Android save leaves the conversation unchanged.
- Unconfirmed group sends retain the exact event ID, discussion thread, text and attachment manifest on device. Reopening restores that pending attempt; matching log evidence or retry acknowledgement settles it without duplicate sends.
- A definite pre-admission refusal restores the editable text and attachment draft. Remove an expired attachment and select it again before sending; uncertain delivery keeps the original immutable attempt.
- Bot and group approvals use the same review as normal chats: the review starts with the exact subject visible in the transcript, request details expand separately, and the available icon actions reflect that request’s allowed scopes. While reading older messages, the waiting status remains visible and Latest returns to the review.
- `bots.desktop` — Observe passively, take confirmed control and hand it back. Landscape places the agent panel beside the desktop; portrait places it below. Tap clicks, one finger pans the magnified view, two fingers scroll, pinch zooms, hold right-clicks, and double-tap/hold drags. A persistent side strip also scrolls. The four main icons open the native keyboard, paste the phone clipboard, reveal more controls, and change control ownership. More holds only utility actions such as fullscreen, panel visibility, refresh, screen power and gesture help; it does not duplicate zoom or click gestures. Special keys and one-shot modifiers accompany direct typing. Paste announces plain UTF-8 text, invokes Ctrl-V without pressing Enter, and supplies the text when the remote application requests it. Its pending indicator lasts through transfer; an unaccepted paste shows a retryable error.
- Bot Chat also renders folder and website server requests, including sandbox lifetime and optional denial reason. Current stock group approvals remain command requests with once/deny choices.

- When opened from a chat, the panel shows its latest assistant message or pending request. Open Conversation to read or queue a message without consuming the main chat draft. Formal approvals and private input are answered in the main chat. Handback can include a note and continuation request; the lease is released before the message is queued. A failed message keeps the note and reports that control was already returned. A screen opened directly from the roster has no selected conversation and only returns control.

- `bots.deliveries` — In a canonical Bot Chat, Background shows requests that bot sent to teammates: queued, claimed, working, waiting for your answer/approval, or failed. Expand a row and use Open teammate chat to enter the exact existing teammate on the same instance. Unavailable targets retain Retry on that destination; this action never creates a chat. A failed status read retains last received rows. Unknown outcomes may already have acted and must not be resent.
- `bots.marketplace` — Browse, search, filter (`All`, `Installed`, `Updates`, `Official`, `Community`), inspect, install, configure and update curated agents from stock Hermes v1.1.3+ (`/api/profiles/catalog`, `/api/profiles/catalog/setup`, `/api/profiles/catalog/update`). Installing always creates a separate non-default profile with `expected_version`/`expected_sha` guards, paused-by-default routines, and an explicit opt-in `Copy active model key` toggle (default OFF). Post-install setup surfaces missing keys/connectors/MCP, 3-phase plugin capability consent (`prepare` → `verify` → `approve`), starter prompts, and reviewed catalog updates (`expected_token`, optional `keep_running`, opt-in `accept_source`). Older servers returning HTTP 404 show a clear unsupported state without faking an empty catalog.
- `bots.remote-agents` — Manage asynchronous standard A2A **Remote agents** directly inside the unified tabless **Bots** roster (`All · Local · Remote` filter chips) and `+` speed-dial (**Marketplace** · **New bot** · **Remote agent**), backed by Wing Companion's `default`-profile host broker and unified with Hermes's native `a2a_agents` config. Works out of the box in bounded **Auto-check (polling)** mode (tapered ~30-minute watch with circuit-breakers that pauses cleanly without failing long tasks) without a host callback URL, or with **Instant push** callbacks (plus sparse safety-net checks) when an optional Callback base URL is configured under **Wing Companion** on `default` (with Desktop parity in `desktop/plugin.js`). Outgoing `delegate_async` dispatches materialize directly in the chat transcript as collapsed-by-default **Message sent** cards (`RemoteDelegationSentCard`, sharing `RemoteReportCard`'s floating-avatar family) with live polling/push/paused status indicators and icon-only manual **Check now** (`POST /a2a/v1/requests/{id}/check`) and **Cancel** (`CancelTask`) controls. Failed remote reports label diagnostic bullets under **Details**, failed or rejected outgoing delegation cards preserve their tool-row timestamp in the footer and expand to show a full failure/rejection callout, sent task, and delivery diagnostics alongside the Background and Remote agent detail views, and uncertain dispatches keep `Outcome unknown` even when carrying an error detail. Pre-save **Test connection** probes `GetTask` support at zero LLM cost and displays a clear delivery scenario banner (**Instant push**, **Push available · Callback not set**, **Auto-check (polling)**, or **Sync only · No polling**). Every remote agent avatar carries a persistent external-agent badge and syncs custom avatars (automatically resized to 256 px / 45 KB) and cached Agent Card metadata via Wing Companion. The floating `+` speed-dial **Remote agent** opens **New remote agent** (live avatar preview with direct image upload, path-capable A2A URL, optional write-only bearer token, pre-save Test connection + Agent Card & scenario preview, per-profile access defaulting to `default`, and `StudioFormActions`). Tapping a row opens **Remote agent detail**, where all agent settings are directly editable without a separate edit screen: inline remote agent renaming (pen icon beside the name, calling `POST /a2a/v1/agents/{agent}/rename` with CAS revision to migrate secret, card, avatar, and delegation history), server-synced avatar upload/removal, shape and color swatches, inline A2A URL and optional bearer-token editing (supporting token removal via `clear_token`, requiring a fresh token or explicit removal on URL change when a token is saved, and confirming token rotation/removal on active delegations via `adminConfirmAction`), live Test connection, per-profile access toggles (auto-enabling `wing_a2a` under one loading cue with partial-failure recovery, or linking to `Deploy Wing`), cross-profile **Delegations** with live status text, icon-only **Check now**, icon-only **Cancel** (`CancelTask` via `adminConfirmAction`), and jump-to-chat, **Delegate via…**, and Remove via `adminConfirmAction` warning on active delegations.

## How to get to it (user POV)

The screen header's connection dot and details follow the screen's captured
instance, including live connection and recovery changes, from either the chat
or roster entry.

Choose **Bots** in the drawer for local Hermes bots and A2A remote agents (`All · Local · Remote` filter chips), or **Groups** for multi-bot discussions. On **Bots**, tap or press-and-drag up from the `+` FAB to launch **Marketplace**, **New bot**, or **Remote agent**, or tap the catalog storefront icon in the header. Tap a name or preview for chat, an avatar for appearance, an installed marketplace bot's catalog icon for setup/updates, or the row menu for Bot settings and View screen. Long-press a profile icon in Chats for Bot Chat.

Open **Alerts** in the main menu to review failed automatic bot, group and
desktop updates. Previously received roster rows and group messages remain
readable during a failed refresh. When no group action is pending, a failed
refresh hides the working pulse until a fresh read confirms activity. Use the
original view's Refresh action to retry and see feedback there.

## Driving it with Wing harnesses

Run `flutter test --no-pub -j 2 test/bots_contract_test.dart test/bots_refresh_scheduling_test.dart` for shared session IDs on distinct profiles and isolated status failures.

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/agent_marketplace_session_test.dart test/agent_marketplace_screen_test.dart test/bots_view_test.dart test/remote_agents_screens_test.dart
  flutter test --no-pub test/bots_contract_test.dart test/bot_group_attachments_test.dart test/conversation_assembly_test.dart test/gateway_approval_panel_test.dart test/bot_group_view_test.dart test/bot_display_client_test.dart test/bot_display_viewport_test.dart test/bot_screen_session_test.dart test/bot_screen_view_test.dart test/profile_composer_queue_test.dart
  ```

  Cross-instance contracts: `flutter test --no-pub test/bot_group_peer_access_test.dart test/bot_group_peer_test.dart test/group_observations_test.dart test/bot_group_peer_view_test.dart`. These cover exact source/target matching, frozen creation, partial joins, uncertain registration, renewal/Stop ordering, retired sessions, authority-bound cache retirement, text-only admission and exact pending-file Retry. The production UI journey holds initial checks and their Retry, create revalidation, room creation, invite, registration and member recovery in both themes at normal and enlarged text, plus reduced motion.

  Hermes v1 group coverage: `flutter test --no-pub test/hermes_v1_groups_test.dart`. It checks exact revision/event ownership, unchanged room/history/drafts, external roster updates, immutable uncertain retries, refusal recovery and exact member-message tool linkage. Production Group options → Edit members and tool disclosures are exercised in both themes at 390 dp/100% and 320 dp/200%, with initial reads and saves held and refused. Capture with `--dart-define=CAPTURE_HERMES_V1_GROUPS=true --dart-define=CAPTURE_FONT_DIR=<existing-font-directory>`; that directory supplies Roboto-Regular.ttf and MaterialIcons-Regular.otf.

  With an explicitly authorized production account, use `python3 scripts/test_existing_hermes_next.py --suite v1-groups --output build/feature-verification/hermes-v1-groups`. The runner creates three isolated QA profiles and records exact room ownership before writes. Require both `HERMES_V1_GROUP_TOOL_RECEIPTS` and `HERMES_V1_GROUP_MEMBERSHIP`, real provider replies, reopen/readback and cleanup. Host fixtures do not establish these production outcomes.

  Current group-control coverage: `flutter test --no-pub test/bot_group_controls_test.dart test/bot_group_attachments_test.dart test/bot_group_draft_session_test.dart test/bots_refresh_scheduling_test.dart test/chat_browser_data_test.dart test/studio_selection_test.dart`. It exercises eligible-member selection and revalidation, compressed Bot Chat identity, persisted reply-thread selection with cancellation and held/failed/retried sends, refused/unknown send identity, exact Discard, capability absence, Stop fences during Send and after failed attempts, shared-setting validation/retry, reported member progress and bounded Continue. `bots_contract_test.dart` also sends Shared settings, Continue and Discard through the production repository/gateway adapter, checks the captured profile and verifies unknown methods and retired operations cannot dispatch. The production screen tests open Shared settings, retain a failed draft, and drive Discard and Continue with requests held in both themes at normal and 200% text. They also open Member activity through Group options, keep long names/tools and missing timing readable, expand exact raw details, and close after scrolling in both themes at normal and 200% text. `bots_view_test.dart` also drives Refresh through the hosted group menu, verifies the exact Retry control stays reachable after dismissal, and retains the captured member-settings/private-chat checks. `bot_group_view_test.dart` holds Refresh across menu retirement and verifies immediate progress, cancellation recovery and departure.

  For operational observations, run
  `flutter test --no-pub test/bots_refresh_scheduling_test.dart test/bot_group_controls_test.dart test/bot_screen_session_test.dart`.
  These tests cover roster failure deduplication, retained group messages,
  explicit group Refresh failure, desktop lease errors, recovery after a
  fresh read or frame, and rejection of late errors after leaving the desktop.

  For the remote-screen connection dot, run
  `flutter test --no-pub test/profile_combined_activity_test.dart test/bots_view_test.dart --name 'shared chat menu and screen|bot screen menu opens the captured display lease'`.
  These production menu paths verify captured-instance status, live LED changes
  and connection details in both themes at normal and enlarged text.

- **Android `bots`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  The four cases are `Android Bots dark-normal`, `Android Bots dark-large`, `Android Bots light-normal`, and `Android Bots light-large`. They retain the original native entry, keyboard, uncertain Send, exact Retry and attachment checks. They also type a group purpose with the Android keyboard, retain and retry a failed settings save, follow Latest from the retained attachment to the new discussion, confirm exact Discard and continue a bounded discussion, holding each request to inspect pending feedback. The same cases create a mixed-instance group with the real Android keyboard, hold invite/register and per-member Retry, recover one failed join, retain removable restored files and send text. These use fixture backend responses; they do not establish deployed group mutation success. For a bounded recovery run, use the existing driver with `--name '^Android Bots dark-large$'` after obtaining the emulator turn.

  ```sh
  python3 scripts/test_nightly_native.py bots --output build/feature-verification/bots
  ```

## Gotchas

New chats carry Wing's mobile client identity and installed version, including
ordinary, project, replacement and canonical Bot Chat creation. See the
[connection attribution checks](connections.md#gotchas). Existing chats retain
their server-owned creation metadata.

Bot Chat and group discussions have different return destinations. Groups show the public discussion and Member activity; the current canonical API does not expose private worker transcripts. Live desktop control needs a running stock desktop and a confirmed lease; fixture lease checks do not establish a real desktop session.

Bot Chats share the [conversation read-acknowledgement behavior](conversation.md#gotchas):
automatic failures go to phone diagnostics without adding a conversation warning.

Clipboard, gesture and handoff tests use the production RFB parser and lease owner. Negotiation uses the stock RFB ExtendedClipboard identifier (0xC0A1E5CE), with a fixture that distinguishes it from ExtendedDesktopSize. They cover Unicode/multiline data, no automatic Enter, loss of control during clipboard read or the remote request, delayed/absent remote requests, visible pending operations and retained notes on failure. The native Bots family verifies Android entry paths; it does not exercise a deployed desktop. `integration_test/bot_screen_live_test.dart` remains opt-in with an explicitly approved live bot and owned emulator.

Unsent uploaded attachments expire on Hermes after one hour. If a stale attachment is rejected, remove it and choose the file again. Group attachment IDs are scoped to the room and committed event; they cannot read member-bot files or arbitrary server paths. Incoming Android shares add content to the group draft and never send it automatically.

For authorized Android + production acceptance, use the `groups` suite in the
[existing-gateway journey](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway).
It uses fresh owned profiles, exact group/task cleanup and real provider execution.

### Teammate delivery verification

```sh
flutter test --no-pub test/bot_deliveries_test.dart test/bot_deliveries_view_test.dart
python3 scripts/test_journeys.py --case 'teammate waits retain exact targets and stale delivery status' --capture-frames --output build/feature-verification/teammate-deliveries
```

The host production route holds automatic and explicit reads separately, keeps
nonempty process/history content, recovers failed process/delivery reads, replaces
an unavailable source and opens an exact canonical target through held lookup,
missing-target error and Retry. Long opening failures remain fully readable by
scrolling, with reachable Retry/Back and header feedback through a held retry.
It checks light/dark at normal and 200% text.
The native case drives Background, retained failures, Retry and exact-target
opening in both themes and text sizes, including unknown-outcome details beside
existing processes. Its enlarged-text destination recovery also reads a long
opening failure to its end, returns to Retry and captures the header Wing while
the exact-target read is held. These fixture paths never send a teammate request or mutate
a deployed backend.

Status refresh runs every five seconds while the canonical Bot Chat is visible
and connected, including after an empty result. Leaving or losing connectivity
pauses it. A failed read stops polling; Retry or reopening Background reads again.
Successful replies disappear from this current list without a completion claim.
Receipt updated is the last receipt write, not an execution start time. The
server retains failed outcomes for its own limited window.
