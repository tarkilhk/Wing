# Connect to Hermes

Verify and save or import a connection, reopen it securely, and recover from authentication or network failure without accepting a cancelled setup.

Feature ID: `connections`.

## Sub-features

- `connections.verify` — Check credentials, the gateway Webapp address and canonical chat authority in place. Check connection updates a permanent compact status area without scrolling or moving the fields and actions. The full-width Check connection action sits above compact result LEDs, with status descriptions for accessibility. The fixed header shows checking progress even while the keyboard closes; Next opens name/save only after success. Edits invalidate the previous check.
- `connections.save` — Persist and reopen the selected connection.
- **Remove instance** clears that instance’s alerts. Other saved instances keep their alerts.
- Saved instance aliases appear in workspace and conversation headers as well as
  the instance picker. Renaming an instance updates a retained workspace without
  replacing its open chat, draft or connection.
- `connections.recover` — Recover temporary connection and conversation failures automatically, with retry delays capped at 30 seconds. Foreground return, network changes and Retry bypass the delay. Authentication or configuration failures remain actionable; setup can be cancelled safely.

A failed HTTP GET gets one immediate transport retry before changing the shared
connection indicator. Cancellation, timeouts and writes are not replayed. If both
reads fail, HTTP access remains visibly limited while a healthy live chat stays
connected; that background failure does not start conversation recovery. Actual
socket loss and Android network loss still trigger recovery.
When Android changes its default network, Wing checks the existing live socket
before replacing it. A responsive socket stays connected without flashing the
recovery indicator; an unresponsive socket follows normal recovery.

Reconnecting carries the conversation's last received events (including
coalesced streaming delta catch-up runs) and outstanding questions through one
stock handshake. Replayed updates appear once even when new live updates arrive
during recovery. A changed server epoch or incomplete replay reloads the
canonical conversation; a missing chat does not discard other chats' recovery.
Background reads refused while a replacement connection is opening cannot
cancel that opening; failures of the current admitted transport still trigger
recovery. Secret responses are never replayed.

## How to get to it (user POV)

Open connection setup at first launch or use **Fleet** in the navigation drawer/rail to inspect all saved Hermes instances (live health, CPU/RAM/Disk telemetry, profiles, update availability, and alerts — refreshed on open, pull-to-refresh, or per-machine Refresh, with a wide-layout header Refresh button) and add or edit an instance. On wide Samsung DeX and tablet windows (`>= 840dp`), Fleet switches to a two-pane Machine Inspector layout. Use Next or swipe left/right between address, sign-in and name/save. Cards follow the swipe and settle into place; an unfinished swipe returns without changing the step. Next stays in a fixed footer. The normal phone layout fits on one screen, with scrolling retained for enlarged text and the keyboard. Check connection stays on sign-in with its results; Next or a forward swipe opens name/save after all checks pass. Completed results remain available across all three cards while the connection details are unchanged. Taking time to choose a name does not require another check. Save explicitly, or import a shared connection, then reopen it.

For a recurring interruption, use **App settings → About → Diagnostic logs → Share**
to export the retained connection timeline and Android network context. See
[local diagnostics](app-preferences-backup.md) for contents and retention.

An existing SSH tunnel or ADB reverse connection on your phone can use
`localhost`, `127.0.0.1` or `[::1]`. Check connection uses that endpoint just as
it does a remote server address.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/studio_selection_test.dart test/connection_address_test.dart test/connection_setup_screen_test.dart test/cloud_connection_journey_test.dart test/connection_manager_test.dart test/server_connection_status_test.dart test/live_chat_status_transport_test.dart test/administration_health_test.dart test/connection_setup_session_test.dart test/connection_setup_transport_test.dart test/connection_import_transaction_test.dart test/secure_connection_storage_test.dart test/connection_diagnostics_test.dart
  ```

- **Android `journeys`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran. The setup driver waits for each control to be reachable after keyboard or card movement; step traces and bounded settling identify stalled native actions. Focused widget checks compare control and result geometry across held checks, success, failure and retry in both themes at normal and enlarged text; gesture checks cover intermediate positions, reversal and reduced-motion navigation.

  ```sh
  python3 scripts/test_nightly_native.py journeys --output build/feature-verification/connections
  ```

For retained-alias and header regressions, run
`flutter test --no-pub test/profile_workspace_registry_test.dart test/workspace_picker_test.dart`.
The registry checks rename reconciliation and reuse without reconnecting; the
picker checks the open conversation and menu in both themes at normal and 200%
text size.

Connection interruptions also appear once in [Health alerts](health-alerts.md).
Opening that alert shows the same connection-details sheet as the status icon,
for the captured instance. It does not switch the selected workspace.

## Gotchas

Wing identifies itself to Hermes as a mobile client with its installed app version.
It repeats that announcement on each connection, after the server greeting and
before connected observers can send work. This descriptive label grants no access.
The same identity accompanies new chats, including project and Bot Chats.

Focused attribution and transport checks:

```sh
flutter test --no-pub test/wing_client_identity_test.dart test/approval_capability_transport_test.dart test/canonical_session_protocol_test.dart test/gateway_headers_transport_test.dart
```

A successful probe does not establish a saved connection. Reopen from Android secure storage. Cancelled or replaced setup must not acquire the next route.

Failed HTTP writes (non-2xx responses, timeouts, and transport or decode
errors) record their method, endpoint family, stage, dispatch status and typed
cause in phone diagnostics. Dashboard writes and multipart uploads enforce
bounded response/inactivity deadlines and abort their underlying HTTP request on
timeout or owner close without replaying uncertain writes. Logs omit
authentication values, response bodies and conversation content; diagnostics do
not change write retry or error behavior.

A standalone Dashboard can pass HTTP profile/history reads but must fail the chat
check. `ProfileGateway` checks `session_authority` in the `gateway.ready` event payload
through the stock event envelope before admitting session requests. Use **Back** to correct the gateway address; sign-in fields are preserved. A known unsupported endpoint
keeps the shared connection LED and health finding failed even after HTTP success;
a fresh canonical handshake clears that observation. Webapp password sign-in keeps
the gateway-scoped session cookies and sign-in binding within the connection’s
existing origin-bound authentication owner, adopts rotated `Set-Cookie` values
from `2xx` responses, and re-authenticates once when public `/api/status`
returns Hermes's signed-out `200` projection behind a gated Webapp.

For deployed chat readiness, also run the [read-only saved-chat recipe](conversation.md).
Fixture success does not prove the configured deployment can reopen chats.

Recovery continues while the saved connection is retained, including when the
server returns after the first five attempts. A healthy socket alone does not
finish conversation recovery. Newer live updates can supersede a resume snapshot;
Wing reads again without treating that race as a connection-settings failure.
Saved pending chats from a previous app process join this same recovery loop.
Once the socket and handshake are live (and the attempt is not retrying a
permanent recovery failure for that profile), the connection indicator reports
Connected and workspace actions remain usable while `session.resume`,
transcript history reads, background pending-chat restoration, and
session-list refresh finish. A single slow RPC timeout does not tear down a
live WebSocket or abort unrelated in-flight uploads; RFC 6455 keepalive pings
and explicit network-change probes detect unresponsive sockets instead.
Workspace refreshes, notification opens on an already-live connection, and
brief foreground returns (such as returning from the camera or photo picker)
keep healthy live sockets connected without flashing Reconnecting or
re-running redundant multi-profile resumes. Live streaming events arriving on
the reconnected socket clear chat recovery without stranding the chat or
looping visible reconnection; foreground returns with queued prompts and
verified-live network route changes also keep a live connection out of
Reconnecting.
A temporary resume or history failure retries automatically in the background
without turning a healthy connection indicator back to Reconnecting; Retry and
foreground return immediately reattempt restoration, including chats that have
not opened yet. A newer live observation triggers a fresh read. The saved
pending journal clears only after the chat, draft and history are restored;
already submitted prompts are not sent again. A permanent refusal remains
actionable, keeps its saved owner, and shows Reconnecting while explicitly
retried.

The existing header Wing shows recovery while history and drafts remain usable.
The icon-only Retry action remains available between automatic attempts and
disables while a recovery request is running.
Leaving a notification opening or disposing its workspace cancels its retries.

```sh
flutter test --no-pub test/profile_resume_freshness_test.dart test/profile_workspace_controller_test.dart test/profile_notification_recovery_test.dart test/profile_focus_recovery_test.dart test/profile_empty_history_test.dart test/workspace_connection_failure_test.dart test/server_connection_label_test.dart test/server_connection_status_test.dart
```

These regressions cover live-update and overlapping-read races, prolonged
startup/chat/notification outages, capped delays, immediate manual/foreground
recovery, permanent failures, disposal and avoiding duplicate submissions.
`connection_manager_test.dart` also covers the bounded read retry and its
cancellation/write boundaries; `profile_focus_recovery_test.dart` verifies that
an exhausted background HTTP failure leaves healthy chat recovery idle and that
subsequent network loss still recovers.
It also covers responsive route changes and failed live checks during an
overlapping conversation recovery.
`profile_empty_history_test.dart` verifies that an HTTP history failure remains
visible and retryable while the live socket stays connected, and that an explicit
history retry clears the limited status without starting chat recovery.

A continuous backward swipe can cross both earlier setup cards. The chosen card stays visible after release; returning to the address retains completed results and entered fields. Changing the address, authentication or access details invalidates the check. Leaving during a pending check still cancels it.

Transport outages use the existing Alerts presentation, so acknowledgement or
snooze does not leave a duplicate outage banner in the workspace. The status
indicator still opens connection details. A failure specific to opening a chat
keeps local recovery beside the affected view.

Saved access also identifies [cross-instance group members](bots.md). Replacing or
removing that access retires pending peer work. Another saved connection with the
same profile name cannot substitute for the member’s installation. Wing reads
existing RoomLink capabilities; endpoint setup remains an operator task.
