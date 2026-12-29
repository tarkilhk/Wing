# Bring files into a conversation

Pick, capture, paste or share content, review it in the intended draft, cancel or remove it, and send only admitted content; restore staged work after interruption.

Feature ID: `attachments-and-sharing`.

## Sub-features

- `attachments-and-sharing.stage` — Review picked captured pasted or shared content.
- `attachments-and-sharing.cancel` — Remove or abandon only the intended draft item.
- `attachments-and-sharing.deliver` — Send admitted bytes once and restore staged work. An accepted attachment stays on its original message when you choose **Interrupt and run next** in the queue.

## How to get to it (user POV)

Tap `+` for the tray above the composer. **Photo library** opens the system photo and video picker at the top left. **Files** is at the top right. The row starts with **Camera** for photo or video capture. Camera opens in Standard quality (compact photo and 720p bitrate-capped video) and offers an **HD** toggle in the top right for full-resolution photos and 1080p video, resetting to Standard on each new launch. With access, swipe through the latest 30 photos and videos. Tap one to add it immediately to the draft. Hold the first item to select several, tap to toggle more, then confirm with the checkmark. Clearing the last selection restores single taps. Tap **Photo library** or **Files** (or slide to them from `+`) to pick one or several items in Android's picker. Camera returns to the originating draft even when another share is waiting for review. For a shortcut, hold `+` and slide up to Photo library, Camera or Files. Release to choose or slide away to cancel. You can also paste supported content or share to Wing from another Android app. Staged photos and videos appear as 96 dp thumbnails in the composer strip (videos include a play badge and duration); tap a thumbnail to preview or play it, use × to remove it, then Send.

On startup, Wing tries to add an unfinished capture to its original draft. If it cannot prepare the file, Fleet keeps the incoming item and shows the reason. **Review** opens the destination chooser without adding the file again. Confirm to retry or choose a different chat. Back leaves the item pending, and the top-bar Discard icon clears it immediately without returning to Fleet. Sharing from another Android app shows immediate import progress while files copy, enters **Add shared content** immediately while destinations load, and reopens review if an earlier share was left pending. Multi-photo shares display a compact 4-column thumbnail mosaic (expanding inline on `+N`, with full-screen swipeable preview on tap) so Destination controls stay visible above the fold.

Generic files are accepted regardless of their names, including public
certificates and dotfiles. Wing stages the selected bytes and uploads them only
when you send.

Groups with bots on other instances accept text only. Their attachment control
explains the limit. Restored editable files remain removable; remove them before
a new send. A text-only Android share can still be staged, while a refused
file-bearing share remains available for another destination. Already-dispatched
uncertain messages keep their original files and exact Retry action.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/attachment_draft_service_test.dart test/composer_draft_store_test.dart test/profile_attachment_parity_test.dart test/home_share_review_test.dart test/shared_draft_review_test.dart
  ```

- **Attachment tray** — `flutter test --no-pub test/conversation_assembly_test.dart test/profile_camera_action_test.dart test/composer_attachment_picker_test.dart test/home_share_review_test.dart` checks immediate taps, held selection, optional access, ordered confirmation and camera return to a draft containing a video with and without a deferred share. The camera return tests simulate the Android channel. The host supplies thumbnails. `./gradlew :app:testDebugUnitTest --tests com.tarkilhk.wing.CaptureActivityTest` checks `CaptureActivity`'s full-screen edge-to-edge preview, adaptive portrait/landscape controls, Standard vs **HD** photo/video quality toggle and saved state, and live physical capture orientation updates. On Android, grant access to sample media, check the live tile, capture a photo and a video with sound in portrait and landscape, and verify that each returns to the original draft with the phone's orientation. Also check cancelling and using the system picker with access denied.

- **Startup recovery** — `test/home_share_review_test.dart` starts with a pending photo and a saved draft containing text and a video. It holds preparation, checks the visible progress and failure, opens Review and confirms a successful retry after a failed attempt.
- **Image preparation:** exercise a full-resolution 4080 × 3060 camera JPEG, codec allocation refusal, JPEG restart,
  PNG output growth, metadata removal and WebP pixel/frame parity.

  ```sh
  flutter test --no-pub test/attachment_image_worker_test.dart test/image_codec_provenance_test.dart test/image_codec_confinement_test.dart
  ```

- **Android `file-transfer`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py file-transfer --output build/feature-verification/attachments-and-sharing
  ```

- **Android `external-share`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py external-share --output build/feature-verification/attachments-and-sharing
  ```

- **Android `clipboard`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py clipboard --output build/feature-verification/attachments-and-sharing
  ```

- **Cross-instance group admission:** the [Bots recipe](bots.md#driving-it-with-wing-harnesses)
  covers mixed-group preparation and text sending through Android controls,
  alongside the existing local-group attachment/picker flow. The focused
  `test/bot_group_peer_test.dart` and `test/bot_group_peer_view_test.dart` cover
  text-only sharing, retained editable files and immutable uncertain retries.
  `flutter test --no-pub test/shared_draft_review_test.dart` drives the production
  share review into a mixed group: text is acknowledged only after its exact
  draft is durable, while file refusal keeps the incoming share available for
  another destination. These mocked native-channel cases prove routing and
  acknowledgement ordering after intake; the Android `external-share` family
  owns the separate OS intake boundary.

## Gotchas

A file picker, external share and clipboard grant are separate OS entry points. A missing staged file must stop dispatch without discarding the newer draft. Its failed-file card remains actionable at the restored reading point; use Latest to inspect the transcript warning. Real camera/OEM behaviour needs its own device evidence.

A single generic file can use the remaining space in the draft's 128 MiB
total. Send hands Hermes the native reference returned for an uploaded file.
The inline context limits apply to references typed or selected in the message.
`test/profile_attachment_parity_test.dart` covers Send and Resume queued
messages for a 21 MiB video, reuse of an accepted upload, and saved display
when a message also contains inline context.
An upload receipt must match its staged item. A mismatched receipt keeps the
cache available and prevents dispatch. Restoring a saved image into a new chat
queues its cached bytes for that chat's runtime.

An image can exceed processing limits even when its compressed file is small.
Dimensions, animation frames and transformed output also affect admission. A
refused image must leave the draft usable and must not become sendable content.

An upload failure or missing staged file shows a readable error beside that
attachment, with Remove still available. Failed transcript image previews keep
Retry available in the tile and gallery; the original attachment remains intact.
Sent video attachments show a cached video-frame thumbnail with a play badge
and duration (pre-seeded locally on send so no re-download is needed), open the
native media player on tap, and fall back to a video card with Retry on fetch
failure or when a remote video exceeds the 32 MiB preview budget.
`test/composer_attachment_preparation_test.dart`,
`test/attachment_preview_image_test.dart`, `test/media_preview_service_test.dart`
and `test/user_message_attachment_test.dart` cover these surfaces.
