# Respond and return from notifications

Receive a reply or input request, act on or open the exact conversation, then read or dismiss it without reviving a settled or dismissed notice.

Feature ID: `notifications`.

## Sub-features

- `notifications.inbox` — Receive a native Android notification when a new unread Hermes Inbox delivery arrives on a connected profile while **App settings → Notifications → Routine Inbox** is enabled; tapping opens that Inbox run directly and reading it settles the notice.
- `notifications.route` — Open the exact notification owner. Reply alerts show the beginning of the answer, including answers longer than the screen, after formatted content settles.
- `notifications.act` — Answer a supported request without duplication, retaining its exact request and turn identity. Review uses the same exact subject and request details as normal, bot and group chats, while keeping the selected approval scope explicit. Folder/site grants open in Wing, show the sandbox lifetime, and reject a decision if the captured target or request changes during recovery. Direct Deny remains available without a reason; open the conversation to include an optional denial reason. A guarded write opens the same supplied comparison and partial warning as in chat.
- `notifications.settle` — Seeing a saved answer clears its reply notice even
  when that viewport already recorded its read receipt. A swipe dismisses the
  exact notice revision. Wing can retry local cleanup without reviving the
  read or dismissed reply, clearing a newer reply or resolving an approval.
- `notifications.monitor` — Watch ongoing work in a compact summary of up to
  three chats or discussions, followed by the remaining count. Unnamed sessions
  include a short session ID. A single watched conversation opens directly;
  multiple conversations open Recents, including when some rows are omitted.
  Initialization alone never starts work monitoring. A validated live-session
  snapshot retires watches for runtimes that have disappeared without inventing
  a completion alert; failed reads retain previously verified work.
  When Hermes emits structured `sessions.changed` deltas (`changes[].session_ids`
  with monotonic `seq` and `broadcast_id`), Wing also reconciles unopened chat
  completions that finish between `session.active_list` snapshots or finalize
  before their idle state is observed, after verifying exact profile ownership,
  visible chat eligibility, baseline/message-count advancement, and a newer
  visible assistant reply. Non-reply mutations, active or unknown states, failed
  reads, `full_refresh` notices, disconnects, and runtime retirements without a
  corroborating delta never invent a completion alert.
  Detached child tasks and background processes reported for a connected
  profile also keep monitoring alive, without opening their parent chat.
  The same conversation appears once across live and detached observations.
  Failed roster reads retain its last known work as reconnecting; a successful
  empty roster retires that observation without generating a reply alert.
  Repeated observations of a certain, still-working runtime refresh its verified
  owner's metadata without checking unrelated profiles. Input, completion,
  changed identities and uncertainty keep full ownership verification. These
  observations do not save unchanged conversation history.

## How to get to it (user POV)

While Wing monitors work, receive a reply or input request in the Android notification shade. Open its exact chat, respond through supported actions, then read or dismiss the notice.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/notification_answer_visibility_test.dart test/group_notification_session_test.dart test/profile_notification_coverage_test.dart test/app_notification_routing_test.dart test/notification_approval_review_test.dart test/native_prompt_controller_test.dart
  ```

  The queued native cold-tap case includes the notification device fixture's
  restart setup. It must preserve the captured profile/chat, reuse both existing
  chats and display the answer above the remembered workspace route.
  Restored profiles must also admit a later message and publish its reply
  without changing the selected chat during recovery.
  Startup Recents reads must preserve the retained notification stream and its
  later reply events. The background device fixture supplies the independent
  Bots transport too; it must not contact a real server during catalog warming.
  Repeated questions use distinct request identities in live events and
  recovery snapshots, so a later question stops monitoring after earlier work
  was answered and completed.

  Long-answer cases verify the first line is visible after Markdown settles,
  in both themes at 390 dp/100% and 320 dp/200%. A visible latest saved
  answer is acknowledged without an extra scroll once a prepared body line is
  visible. Avatars and clipped leading space cannot acknowledge an unseen answer.
  Hidden/background readers,
  failed history and model-only rows cannot acknowledge an unseen answer.

  `flutter test --no-pub test/chat_notification_coordinator_test.dart test/app_notification_routing_test.dart test/chat_notification_preference_refresh_race_test.dart test/plugin_turn_notification_sink_test.dart test/inbox_tabs_and_notifications_test.dart`
  holds or fails local journal and Android operations. A read recorded before
  cancellation survives reconstruction, and retrying an older read leaves a
  newer alert and any pending approval available. Cold startup processes later
  swipe receipts and restores unrelated unread notices when one dismissal's
  write fails. Wing acknowledges that Android receipt after persistence succeeds.

  Refused turns retain stopped/attention notification semantics with the
  Message refused title and Try a different query guidance, including a refusal
  received in a reconnect snapshot. An outstanding status target uses a passive
  notice until visible; it cannot acknowledge an earlier assistant instead.
  `profile_composer_actions_test.dart` covers that visibility receipt, and
  `profile_workspace_controller_test.dart` covers recovered publication without
  resubmitting or consuming the next draft.

  For monitoring summaries and outage recovery, run:

  ```sh
  flutter test --no-pub test/background_monitoring_activity_test.dart test/notification_outage_recovery_test.dart test/profile_workspace_registry_test.dart
  ```

  The many-unnamed-chats case retains twelve distinct unfinished chats through
  an outage while displaying three identifiable rows and `9 more chats`. Recovery
  updates the count, restores single-chat tap routing and removes the summary
  after all work finishes. Existing cases cover bot names, shared discussions,
  connection isolation and uncertain completion.
  The outage suite also checks that initializing twelve unopened chats and an
  idle loaded chat starts no watch, disappeared/replaced runtimes retire, and
  an unrelated metadata failure cannot retain an absent runtime. Invalid
  snapshots and unknown states preserve verified work. It also verifies
  delta-backed completion recovery for short independent-client turns between
  snapshots (across profiles and for runtimes finalized before idle), silent
  filtering of renames, user-only prompts, internal/archived sources and bot
  exchanges, safeguards across unknown states, read failures, `full_refresh`,
  disconnects and overflowed baselines, and single-alert deduplication with
  clean read settlement.
  `test/detached_work_test.dart` covers profile-scoped detached discovery,
  transport reuse, overlap, failed versus empty rosters, metadata isolation,
  late responses and obsolete connection retention. It also opens the
  production Recents row in both themes at normal and enlarged text.

- **Android `notification-actions`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py notification-actions --output build/feature-verification/notifications
  ```

- **Android `notification-restore`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py notification-restore --output build/feature-verification/notifications
  ```

  The driver waits for the resumed fixture after each launch using a read-only
  readiness endpoint. A startup timeout reports the last stage from that app
  process and includes only the stage and failure type. The journey checks
  the same silent Android slot after force-stop, exact read acknowledgement,
  and absence after a later read or swipe dismissal.

  For phase timings, build the isolated notification QA APK with
  `--dart-define=WING_PERF_INSTRUMENTATION=true`. On the owned emulator, add
  `--timings-output build/notification-timings.json` to the
  `scripts/test_native_notification_restore.py --serial <emulator>` command.
  After the swipe, the driver waits for its exact receipt in Android's saved
  queue or Wing's saved journal before force-stop. Relaunch must settle that
  revision and keep its slot absent.

- **Android `notification-counts`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py notification-counts --output build/feature-verification/notifications
  ```

- **Android `notification-cold`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py notification-cold --output build/feature-verification/notifications
  ```

Active live voice has its own ongoing Android notification with Mute/Unmute, End voice and return-to-chat actions. Its service lifetime is independent of ordinary chat notification monitoring. See [voice](voice.md).

## Gotchas

Use only the owned QA package. Android notification permission and battery policy are prerequisites. Opening, reading and dismissing are different actions; verify restore and cold entry separately.

For detached work discovery through Android connected to an existing production gateway,
use the [selected Hermes production recipe](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway).
Its named outcomes and stated prerequisites distinguish real production actions
from fixture recovery coverage.

App settings shows a persistent error when background notification monitoring
fails. Its Retry icon shows progress until the monitoring attempt settles and
disables duplicate taps. `test/background_monitoring_settings_test.dart` covers
failure, held retry and recovery in both themes and text sizes.

Shared group observations retain the captured host installation, authority epoch
and frozen member targets. A replacement catalog retires old message reads and
notification discovery writes, even when the room ID is unchanged. The cache
boundary regression is `test/group_observations_test.dart`; notification cursor
and delivery behavior remains covered by `test/group_notification_session_test.dart`.
