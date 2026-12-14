# Investigate and manage health alerts

Configure local thresholds, receive an incident, acknowledge or snooze it, and observe recovery or renewed escalation at the correct time.

Feature ID: `health-alerts`.

## Sub-features

- `health-alerts.connection` — Receive one connection alert per instance when
  server access or live chat is interrupted. Open its connection details to retry;
  acknowledge or snooze it through the existing controls. Repeated failures and
  retries retain the same occurrence. Confirmed server and live recovery clear
  it; unknown observations retain it as last known. A chat-specific opening
  failure on healthy transports does not create a connection alert.
- `health-alerts.operational` — Review failed background reads and service
  updates. A fresh success for the same operation clears its issue.
- `health-alerts.grouping` — Review one card per affected target and recovery
  path. The badge counts cards that need attention. Each finding retains its
  own recovery status.
- `health-alerts.configure` — Save valid local threshold rules.
- `health-alerts.respond` — Acknowledge or snooze the intended occurrence, or undo either choice.
- `health-alerts.recover` — Clear an issue on confirmed recovery or when its instance is removed. Removing the last instance clears the header badge.

## How to get to it (user POV)

Choose **Hermes health** in the main menu. When unresolved alerts exist, the
**Alerts** section appears at the top and lists current alert groups, including
acknowledged and snoozed ones; when none exist, the section is hidden so
**Host** leads the screen. Tap a row to review its findings, acknowledge
or snooze them, undo a choice, or open the recovery destination when available.
The header warning triangle opens Quick view with one card per group that needs
attention, anchored beneath the icon. Both views show a tick for acknowledged
groups and a snooze icon with the earliest expiry. A new finding can bring an
acknowledged or snoozed group back to the badge.

If a connector needs sign-in and its last test failed, its card leads with the
sign-in warning and shows when the test failed. Recovery of the sign-in warning
leaves the same card available for **Test connection**. A passing retest clears
the failed-test finding. Opening either alert view dismisses any
brief announcement. Tap the sliders in the **Hermes health** top bar to open
**Alert settings** and edit this device's monitoring rules.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/health_alerts_test.dart test/health_alerts_ui_test.dart test/administration_connector_health_test.dart test/administration_health_session_test.dart test/connector_runtime_test.dart
  ```

  The two Alerts suites cover drawer entry when no alerts are active (hiding
  the empty Alerts section while keeping top-bar Alert settings available),
  retained acknowledged and snoozed rows, reversal, anchored card geometry
  during saves and recovery while the selected issue is open. They also cover
  profile, connection and operational alerts with host monitoring off and
  independent host-read recovery after the shared refresh settles.
  The connector alert case opens Quick view from **Versions & updates** and
  checks that sign-in and failed-test findings share a card while a second
  connector counts separately. It checks group acknowledgement, the recovery
  sequence and that resolved connector tests stay out of Hermes health in both
  themes at normal and enlarged text.
  The saved-incident test checks that renamed labels preserve the captured
  connector target and that runtime recovery leaves its failed test available.
  The host resource refresh tests also check that two failed reads share one
  card while each read still clears independently.

  Run `flutter test --no-pub test/app_notification_routing_test.dart --plain-name 'removing the last instance'`
  to remove the last instance through its menu. The welcome screen has no alert
  badge, its saved incidents are cleared, and a late read from the removed
  instance cannot raise an alert.

- **Android `health-normal`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py health-normal --output build/feature-verification/health-alerts
  ```

  The normal and enlarged Android scenarios open the inline list through the
  drawer, verify snoozed and acknowledged rows, and edit a threshold through
  the Alert settings icon with the Android keyboard.

- **Android `health-large`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py health-large --output build/feature-verification/health-alerts
  ```

- **Android `health-retention`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py health-retention --output build/feature-verification/health-alerts
  ```

## Gotchas

The Health monitoring switch controls CPU, memory and disk alerts. Profile
monitoring has its own switch. Profile, connection and operational issues
remain available with host monitoring off. They
use the existing connection and read owners. Background failures covered by a
known server access outage share its connection incident. The connection status
indicator remains available when an alert is silenced. The connection outage
and recovery-control cases in the host suites cover acknowledgement,
snooze/restart, unknown and partial recovery, failed and successful retry,
both themes and enlarged text. Capture the recovery UI
with `--dart-define=CAPTURE_ALERTS=true` and
`--dart-define=CAPTURE_ALERT_DIR=build/design-previews/connection-alerts`.

These are device-local in-app alerts, distinct from Android notifications. Durations, hysteresis, snooze deadlines and fresh recovery determine the outcome; a warning icon alone is not proof.

Connector failures clear when a confirmed inventory read shows their failed
connectors removed or disabled, including readback after Remove connector.
While collection is active, unresolved connector issues get inventory-only
checks every 15 seconds and on foreground resume, using the captured profile
even when another profile is selected. This includes acknowledged and snoozed
issues. Unavailable or incomplete reads retain the issue; deleting one of several
failed connectors retains the others. Recovery persists across restart. These
checks never run connection probes or launch connector programs.
The same confirmed recovery updates an already-open connector list or detail
and removes the saved runtime incident. A historical failed connection test
retains its separate retest requirement.

On activation, Wing also reads cached connector status for the connection's
discovered profiles. A warning can appear for an unselected profile without a
previous alert. Subsequent periodic checks focus on unresolved findings.

The host suites above cover the real alert → connector → Remove connector path
in both themes and text scales, automatic cross-profile checks, unavailable
reads, resume, saved-incident recovery and late inventory completions.

Connector cards share a group only for the same saved connection, profile,
connector name and configuration or plugin owner. Each card opens that connector.
A connected, disabled or ready-on-first-use runtime observation can clear a
runtime finding. When a connector has a cached runtime error, a passing
**Test connection**, returning from an approved OAuth **Sign in**, or
**Reconnect MCP tools** triggers a profile-scoped Hermes MCP reconnect and
refreshes `ConnectorInventory` so confirmed recovery clears the runtime alert
immediately. Confirmed provider access/credential, model selection and tool
setup saves likewise trigger targeted profile-health re-reads and clear their
alerts immediately once Hermes confirms recovery, including when another profile
is selected. A completed connection test clears or updates the test finding.
Configured, connecting, missing or unavailable runtime retains the last known
finding. Confirmed inventory removal, disablement or an owner change retires
the target, including when another profile is selected.

The statistics and pressure reads from a Host resources refresh have one card.
The memory, disk and CPU threshold groups each retain their metric. Profile
summaries and other operations use their own alert groups unless their producer
identifies a shared recovery path. Live-chat background-command watch alerts
(**Background commands unavailable**) are suppressed during live-transport
disconnects/reconnection, clear when switching away from that chat or on
confirmed refresh, and are not resurrected across cold app restarts.
