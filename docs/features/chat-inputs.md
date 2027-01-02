# Send, steer and revise work

Write and send, queue or steer a prompt, edit a queued or saved message, regenerate or fork an answer, and recover a draft or uncertain submission after interruption.

Feature ID: `chat-inputs`.

## Sub-features

- `chat-inputs.interactive-answers` — Sending choices from an [interactive answer](conversation.md#interactive-answer-verification) preserves the composer draft and returns the selected labels to the originating private chat.

- `chat-inputs.send` — Submit once and preserve newer unsent text, including quote-replying to a specific message (`reply_to` bar above composer and tappable quote header on sent/Desktop user bubbles jumping to the original row, retained in immutable `QueuedPromptDraft.replyTo` across editing, persistence, and runtime replacement) and citing selected transcript text (long-press or right-click selection → **Cite** / icon-only **Cite selection** in code blocks inserts compact removable inline citation chips directly at the composer cursor across normal chats, Bot Chats, and group discussions, with optional per-citation notes, atomic Backspace reconciliation, durable draft/queue/steer persistence, in-place Markdown blockquote `> ...` serialization to stock Hermes, and interleaved quote cards in sent user bubbles). Peer-client user prompts and screenshots appear live on `message.start` without duplicating own optimistic submits; canonical connections negotiate explicit attachment management via `runtime.describe` before staging uploads; audio/video clips stage via `media.attach_bytes` (or direct `POST /api/chat/media-upload` staging receipts for larger clips) for native multimodal ingestion; attachment-capable commands (`/review`, `/refine`) carry staged attachments through `slash.exec` honoring `attachments_used`, prompt-invoking commands carry them through submission, and other output-only commands retain them; steering supports text, attachments, or both together under one revision. A sent message stays one bubble when Hermes begins processing it, including when processing starts before acknowledgement. Separate submissions with identical text remain separate. When leaving after Send, [conversation reading position](conversation.md) retains the sent-message boundary so the reply opens at its beginning.
- `chat-inputs.landscape` — Normal chats, Bot Chats and group discussions use the same responsive composer. Read with a one-row composer on landscape phones. Send/Stop stays visible; expand the controls to reach attachments, context and model options. With the keyboard open, the field and Send/Stop stay on one row; expanding dismisses the keyboard.
- `chat-inputs.identity` — Every writable conversation and its Recents preview uses the same message field and toolbar arrangement. Attachment controls start at the left and Send/Stop stays at the right, even when a discussion has fewer controls. Dictation stays inside the field. Tap Attach file for the same floating tray in normal chats, Bot Chats and discussions. Hold and slide for direct source selection. Photo library and Files flank the heading above the camera and recent media. Tap a recent item to attach it or hold to begin ordered selection. Tap either picker icon (or hold `+` and slide) to pick one or several items. Camera is disabled when capture is unavailable. Attached image thumbnails open the same viewer with visible loading and failure feedback.
- Dismissing the Android keyboard restores the composer to the bottom, including interrupted keyboard animations and returning from another app. Drafts stay intact; a still-visible keyboard retains its space.
- `chat-inputs.queue` — Queued prompts receive the same grouped questions as immediate sends when Hermes supports them. Available controls come from each accepted message. Edits retain authored text and selected references and replace a still-queued message at the tail, steering stamps `submission_id` to prevent duplicate mid-turn bubbles and reconciles lost acks via `prompt.receipt.steer_evidence` (`consumed` vs `needs_confirmation`), and cancellation names its admission. The queue starts as a compact expandable count. Unknown outcomes, unconfirmed delivery and steering failures remain visible while collapsed. Details retain complete selectable text and exact Copy. Unsupported actions are omitted; supported actions explain temporary restrictions when tapped. Notes and continuation requests from the remote screen are queued independently and preserve the main draft, references and attachments, even when the text matches.
- `chat-inputs.revise` — Edit, restore or regenerate using revision-fenced saved row targets, or edit a saved or currently in-flight user prompt (including prompts with image/file attachments) while an assistant turn is ongoing (stopping the active turn, waiting for confirmed idle across transient `snapshot_superseded` polls, matching the persisted row across REST/local and `session.history` projections, then rewinding any persisted row and resending). Deep revision explains the number of later user turns removed; ongoing-turn edits explain that the current reply stops before resending and keep the impact copy stable while submitting; harmless last-turn regeneration remains immediate. Fork requires an idle source and a saved active answer. Tapping Branch while unavailable explains the restriction in an anchored toast and stays in the conversation. An answer archived by compression explains that a more recent answer is needed; waiting or reloading cannot make that archived answer branchable. After context compression a valid fork copies the active context, including the hidden summary, through the selected answer; archived turns remain in the original chat.
- Folder and website approval requests retain their own lifetime after a turn ends. Review the target and access scope in the conversation; Reject reveals an optional reason without using the composer draft. See [supervising work](chat-activity.md).
- `chat-inputs.clarify` — Use the explicit icon in a waiting question to answer with literal composer text, including text beginning with a slash. This reply does not invoke commands or expand skills; references and attachments use their own submission paths. A newer draft is never consumed by an earlier answer. Refused turn controls (`session.interrupt`, `session.steer`, `session.redirect`, `approval.respond`, `clarify.respond`, `prompt.cancel`) never advance the cached `execution_generation` ahead of observed turn announcements (`session.mutate` refusals retain fence adoption).

Group message Reply selects an existing discussion thread and mentions its member author. Cancel reply clears that selection. The room draft retains reply context across reopening and uncertain-send retry; see [Bots](bots.md).

A safety-refused turn retains its original text and explanation as passive
history, without saved-message replay controls. It never consumes a newer draft
or resends automatically; see the [refused-turn recipe](conversation.md#gotchas).

## How to get to it (user POV)

Write in the chat composer and Send. The GPT-Live phone icon sits beside the dictation microphone; the + attachment action stays in the toolbar. Hold the action button for steer or queue choices. Expand the queued count, then tap or long-press a message to open the same detail/action sheet and choose Edit; use message actions to edit (even while an assistant turn is ongoing, including on the current in-flight prompt) or Restore saved checkpoints, and saved-answer actions to regenerate or fork.

Paths such as `/tmp/report.md` are ordinary prompt text and can be queued,
edited or steered. Catalog-listed skills produce prompts and use those same
actions, with their instructions expanded when submitted. Recognized commands
run through Send rather than entering the prompt queue.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  `flutter test --no-pub test/conversation_assembly_test.dart` checks the actual
  attachment glyph position and target width across normal and group routes,
  both themes, enlarged text, portrait keyboard and expanded landscape states.
  It opens the attachment tray through both production routes and checks the
  order, alignment and size of its icon buttons. It also verifies cancellation,
  hold and slide, source dispatch, recent media selection and Camera availability.
  `flutter test --no-pub test/recent_conversation_switcher_test.dart --name 'group passive card'`
  checks the same geometry in passive group previews without enabling actions.

  The native keyboard regression replays Android's resume sequence against
  Flutter's actual inset callback: an animation without a new inset delivery
  must not restore the previous animation's keyboard height. It also checks
  normal intermediate frames and preservation of a still-visible keyboard:

  ```sh
  (cd android && ./gradlew :app:testDebugUnitTest --tests io.flutter.plugin.editing.ImeAnimationCacheTest)
  ```

  These JVM checks establish native inset delivery. `phone_reading_test.dart`
  checks the resulting composer layout and draft retention in both themes and
  at enlarged text; physical keyboard transitions remain a separate device check.

  ```sh
  flutter test --no-pub test/phone_reading_test.dart test/profile_composer_queue_test.dart test/profile_composer_actions_test.dart test/profile_prompt_reply_transport_test.dart test/profile_vault_server_request_test.dart test/canonical_session_protocol_test.dart test/composer_steering_delivery_test.dart test/saved_message_actions_test.dart test/saved_prompt_edit_sheet_test.dart test/native_prompt_controller_test.dart test/profile_question_delivery_test.dart test/profile_references_test.dart test/composer_citation_test.dart
  ```

- **Fork after compression:** `flutter test --no-pub test/answer_versions_test.dart`
  drives the saved-answer Fork control through held preparation, creation and
  readback, failure and retry, both themes and enlarged text. It checks that a
  valid compressed fork opens, the original stays intact, an archived target is
  refused before creation, and genuinely missing, extra or changed copied
  messages still fail validation. Independent stock-shaped source/child snapshots
  verify reopen with new saved row IDs, numeric archive flags, retained tool rows,
  differing RPC display text, and compressed histories across the 500-row page
  boundary. Corrupting the hidden summary also fails validation.

  Blocked and known-compacted answer taps use the production Branch control in
  both themes and at normal and doubled text size, including toast expiry,
  repeated taps and a later successful branch:

  ```sh
  flutter test --no-pub test/saved_message_actions_test.dart --plain-name 'branch explains why'
  ```

  If compression happens after the displayed history was loaded, fresh reads
  distinguish that archived answer from a genuinely missing saved identity.
  Neither failure creates a child or substitutes another answer.

- **Android `journeys`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py journeys --output build/feature-verification/chat-inputs
  ```

- **Android `queue-editing`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py queue-editing --output build/feature-verification/chat-inputs
  ```

The phone action starts live voice using the active profile’s native Hermes GPT-Live settings. New queued voice work carries Hermes’s native voice surface and recent spoken context through the durable outbox. Voice work is independently queued or steered without consuming the typed draft; dictation is unavailable during a call. See [voice](voice.md).

Secure-input replies are covered by
`flutter test --no-pub test/profile_prompt_reply_transport_test.dart test/sensitive_server_request_test.dart test/profile_sensitive_prompt_delivery_test.dart test/profile_vault_server_request_test.dart test/gateway_sensitive_prompt_panel_test.dart`.
Enter a requested secret in its dedicated masked form and use its icon-only
confirmation. The form shows submitting feedback until Hermes confirms the
original request resolved. Cancel sends an empty response. Timeout, interruption
and connection loss never imply that the password was accepted; passwords stay
outside drafts and saved history and are never replayed after reconnect. The
transport suite also drives the native roadmap fixture through the production
controller, so the Android vault journey uses that same response boundary.

## Gotchas

Opening the context ring, scrolling its prompt-cache details and retrying a failed
read preserve the composer draft, focus and native keyboard. Its ring remains
an occupancy indicator even when cache timing is available without occupancy.
The exact `draft model slash find outputs and context use the production chat`
Android case in [model selection](model-selection.md#driving-it-with-wing-harnesses)
checks the open and close controls with the real keyboard and extra-large text.
The host context tests cover retries, departure and other text sizes.

Tap and long-press share the queued-message detail/action sheet. Support,
current eligibility and rejection wording come from the queue owner and update
while the sheet is open. `profile_composer_actions_test.dart` covers the compact
count, bounded expansion, full text and exact copy with held feedback, visible
unknown/uncertain outcomes while collapsed, capability changes, temporary
restriction explanations, attachment-action omission and draft preservation.
The render matrix uses both themes at 390 dp/normal text and 320 dp/200% text.
The queue heading wraps independently of the bounded message list, so paused
and review status cannot consume the rows' viewport at enlarged text sizes.
`composer_steering_delivery_test.dart` distinguishes unsupported edits, unknown
outcomes and removed entries; `profile_composer_queue_test.dart` covers exact
server admission identity and cancellation/steering. Run:

```sh
flutter test --no-pub test/profile_composer_actions_test.dart test/composer_steering_delivery_test.dart test/profile_composer_queue_test.dart
```

`profile_activity_status_test.dart`, `image_paste_test.dart` and
`conversation_outbox_screen_test.dart` open the compact count before inspecting
queued rows. They cover connection changes, queued image retention, durable
offline FIFO and editing a newer draft while delivery remains unconfirmed:

```sh
flutter test --no-pub test/profile_activity_status_test.dart test/image_paste_test.dart test/conversation_outbox_screen_test.dart
```

The pending API has no reliable internal-message discriminator. Keep unclassified
entries inspectable without guessing from their text or missing controls. Typed
process updates already use [Activity](chat-activity.md); its existing receipt
rendering remains the destination when those facts arrive.

A clarification set appears in one form. Stage every answer, including explicit
per-question skips, then use the single confirmation action. Hermes locks answers
in order; if a later lock fails, confirmed answers stay locked and remaining
answers remain editable. Answers from another device and expired requests retire
the matching controls. Skip clarification cancels the request while retaining answers already locked by Hermes.
With the keyboard open, pending input keeps room for its actions while a tall
composer scrolls. On short screens, the input-navigation control uses a separate
side gutter so it cannot cover the form's actions. The clarification heading,
questions and partial-answer error share a scroll area above the fixed action
footer, keeping failure recovery reachable at enlarged text. The minimum and
landscape cases in `profile_question_delivery_test.dart` verify error reveal,
retained answers, held retry feedback and the unchanged composer draft.

A cut-off reply or exhausted turn budget offers an explicit Continue action.
It submits a new continuation while preserving the composer draft. Model and
provider recovery never automatically resend the failed request. Local endpoint
failures offer model recovery and endpoint guidance, without provider sign-in.

```sh
flutter test --no-pub test/gateway_clarify_test.dart test/profile_question_delivery_test.dart test/profile_prompt_reply_transport_test.dart test/turn_failure_test.dart
```


Accepted steering stays compact only until Hermes adds the message to saved
history. It then becomes a normal user bubble with formatted text and Copy;
reopened chats show saved steering in that same form. The `steer becomes a
normal bubble in saved history` cases drive Steer, acceptance, history refresh
and Copy in both themes at normal and enlarged text. Projection and cache
restoration are covered by:

```sh
flutter test --no-pub test/profile_steering_feedback_test.dart test/profile_composer_actions_test.dart test/workspace_reading_snapshot_test.dart test/reading_snapshot_message_test.dart
```

The `one sent bubble through processing start` cases in
`profile_composer_actions_test.dart` drive Send with a held acknowledgement and
check both event orders, history replacement and separate identical-text inputs
in both themes at normal and enlarged text sizes. The attachment case in
`profile_message_presentation_test.dart` checks that the original authored text,
attachment and presentation identity survive the start event:

```sh
flutter test --no-pub test/profile_composer_actions_test.dart test/profile_message_presentation_test.dart
```

Successful acceptance uses the receipt and live queue updates without an extra
conversation refresh. A newer processing event must not become a false
"Remaining unsent work could not be saved" warning or pause the queue. The same
Send cases exercise this race; `profile_composer_queue_test.dart` also verifies
that a genuine local save failure still reports the problem without resending
accepted work.

Tap or hold an accepted message and choose **Interrupt and run next** when
offered. Confirm to interrupt the current turn and resume a stopped queue.
The selected message runs ahead of the others with its original attachments
and quote. The remaining messages keep their order. If confirmation is lost,
check the queue before deciding again.

Stop holds messages Hermes already accepted and pauses unsent work that Wing
still owns. The queue shows Paused when Hermes reports its hold or Wing has
paused local rows. Resume queued messages releases the Hermes hold, then checks
history before resuming any local work. Hermes also releases the hold on a new
accepted user submission or gateway restart. Stop and Resume use the existing
header Wing while requests settle. The `Stop and Resume use the Hermes queue hold`
widget cases in `test/profile_composer_actions_test.dart` drive both controls
through held requests and verify the owner verdict.

A fresh Send with an empty outbox proceeds after a stopped or failed reply,
even if an earlier empty queue was paused. Older paused or uncertain messages
stay held. Tap a queued row and use **Resume queued messages** to continue them.
The `fresh Send after` host cases cover terminal replies and removing the last
paused item. Resume-only failure and direct-error cases keep older work durably
paused until explicit Resume. `fresh Send after interruption shows delivery feedback` drives the
actual Send button with held acceptance in both themes at normal/enlarged text:

```sh
flutter test --no-pub test/profile_composer_queue_test.dart test/profile_queue_submission_ownership_test.dart test/profile_composer_actions_test.dart
```

A lost acknowledgment retains the original submission ID and exact prepared payload before dispatch. Recovery may query that same idempotent input by replaying its exact request; it never creates a fresh input from matching text. Unknown execution requires explicit acknowledgment of that admission and generation, without rerunning it. Server-accepted work survives phone process death. Local upload and unsent draft preparation remain on the phone. Secret input must not enter durable draft/history storage. Provider generation needs separately authorized disposable QA state.

For authorized Android + production acceptance, use the `sessions` suite in the
[existing-gateway journey](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway).
It verifies real batch answers and a distinct model reset in owned QA chats.

Groups containing a bot from another instance accept text only. New file staging
and new attachment sends remain unavailable; restored editable files can be
removed without losing the text. Text-only Android shares still populate the
draft. A previously dispatched message with unconfirmed files keeps its exact
Retry action and cannot edit that payload. The group owner and rendered controls
are covered by `test/bot_group_peer_test.dart` and
`test/bot_group_peer_view_test.dart`.
