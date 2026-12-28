# Inspect versions and control updates

Check available versions, confirm the update channel, follow status and read long logs. Main follows the selected branch's latest commit; release updates retain their reviewed target.

Feature ID: `versions-updates`.

## Sub-features

- `versions-updates.check` — Read current and available versions from stock
  Hermes update checks. Cloud-managed instances show installed identity with
  Refresh server version; host update and channel controls are omitted and
  cannot dispatch. When a self-hosted official `NousResearch/hermes-agent`
  checkout reports an available update without a commit count (`behind: -1`),
  Wing reads verified source-check metadata on demand and falls back to a
  public paginated GitHub comparison without sending backend credentials,
  labeling GitHub-sourced summaries accordingly.
- `versions-updates.channel` — Use the tune icon beside the channel (shown when `GET /api/hermes/update/check` reports `channel_selectable: true`) to switch between **Stable**, **Canary**, and **Main (Every commit)** via stock `POST /api/hermes/update/channel`. The editor opens immediately during an availability refresh, shows progress until settled, surfaces managed-lock (403) and busy/non-git (409) refusals without altering prior selection, and stays reachable after failed checks with retry before saving.
- `versions-updates.confirm` — Main can advance on the same approved branch. Changed installation, channel, branch, rollback intent or release target requires review. A refused attempt shows a timed warning beside the update actions.
- `versions-updates.follow` — Save the outstanding update on the device before dispatch, follow its progress through interruptions and reopen, and scroll newest-first logs in a viewer capped at 16 text rows. The single rightmost sync control checks progress while an update is outstanding and availability otherwise. Another update and channel changes stay unavailable until the matching server action reports a final result.
- `versions-updates.cancel` — See the reported wait for active work and cancel
  the tracked self-hosted update when Hermes offers cancellation. The card
  follows cancellation until Hermes confirms the update has exited.

The separate [Wing plugin section in App settings](app-preferences-backup.md)
checks the companion plugin’s GitHub release and installed versions across profiles;
it does not upgrade Hermes itself.

## How to get to it (user POV)

Open connection details and its Versions/server-update controls. Check availability, inspect the exact target and confirmation, then follow status or independently scroll the log.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/backend_update_controller_test.dart test/backend_update_store_test.dart test/backend_version_card_test.dart test/backend_update_model_test.dart test/backend_version_identity_test.dart test/gateway_headers_transport_test.dart test/studio_selection_test.dart
  ```

  The gateway transport suite supplies an empty device-preferences store and a
  local HTTP server, then verifies that profile readers and repeated Versions
  openings share one password sign-in.

- **Android `journeys`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py journeys --output build/feature-verification/versions-updates
  ```

## Gotchas

The fixture journey proves update refusal, not a real server upgrade. A deployed update requires separate operator authorization. Readable log scrolling must not move surrounding actions. The sync control keeps its horizontal position before, during and after an update; explicit progress reads acknowledge the wait, while automatic snapshots remain quiet. The host card suite checks both themes and enlarged text, independent inner scrolling and the 16-row viewport.

Refusal warnings expire four seconds after appearing, extended by Android's
accessibility timeout. Reopening confirmation reviews the refreshed target;
a new refused attempt can show a new warning. Refusals without update output
do not open an empty log area. The host card suite drives changed-target
release confirmation twice in both themes at normal and enlarged text and checks expiry.
Unconfirmed update requests and failed or partial update outcomes retain their
status and recovery information.

The channel selector remains visible when a check fails. Opening it without a
verified channel immediately shows progress; its Check update channel control
retries failures. Saving requires verified installation details. Closing the
editor during a read retires its presentation without saving.
The host card suite also checks opening during a held page refresh in both
themes/text sizes, shared-read completion, failure/retry and departure, plus
confirmation followed by a Main target advancing before dispatch.
Refreshing also reconciles a preview channel changed on the server while
preserving an unsaved Stable/Main choice.

Update tracking belongs to the saved connection and server origin. Starting an
update saves a non-secret marker before the request leaves the device. Once accepted, the card renders the shared `StudioOperationBanner` pulsating
status card (**Starting update…** / freshest installation log line truncated to
one line with an ellipsis, falling back to **Update ongoing** before output
arrives / **Waiting for active work to finish** / **Cancelling backend
update…**, without a progress ring inside the banner), then settles into a
steady green **Backend update succeeded** confirmation that auto-dismisses after
5 seconds (or on manual close) while keeping **Update logs** available. Temporary progress failures retain
the marker and logs, show **Update ongoing. Waiting for the server to reconnect.**,
and retry with delays capped at 30 seconds. Reopening Wing or Versions resumes
progress checks before checking for another available update.

Success, failure, partial completion and refusal require a terminal receipt
carrying the accepted action ID. Cancelled requires a terminal receipt or a
confirmed cancellation in the status requested for that exact action. A missing/mismatched receipt,
reused process ID, timeout or app restart never clears it. An unconfirmed request
stays **Update outcome not yet confirmed** and is never submitted again
automatically. A direct refusal or a request known not to have been sent can
retire its marker. Failed local storage must not dispatch an untracked update.

The card tests hold the cancel request through its immediate progress feedback
and observe the terminal result in both themes and text sizes. The controller
suite verifies that a newer update's status fields cannot become cancellation
controls for the tracked action.

The source-check protocol number does not gate updates or channel changes.
The controller suite verifies that fresh stock metadata enables the exact target
and channel controls regardless of its protocol number, while stale records and
mismatched installation identities leave updates unavailable.

Cloud ownership follows the captured saved instance or stock Cloud hostname,
including staging. A model provider name never determines update ownership.
`hermes023_administration_test.dart` checks that Cloud reads only health and keeps
the installed version visible in both themes and enlarged text.
