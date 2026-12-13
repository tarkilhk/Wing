# Personalize and back up Wing

Change appearance or device preferences, export connections and settings, then restore them with the intended passphrase and credential retention.

Feature ID: `app-preferences-backup`.

## Sub-features

- `app-preferences-backup.wing-plugin` — See the latest GitHub release and each backend profile’s installed Wing plugin version. Install, update and enable Wing in one profile or across all profiles through Hermes. See how many profiles grant conversation.cards, ask default to set up profiles with missing grants, and enable the answers toolset for an individual profile.
- `app-preferences-backup.diagnostics` — Export recent local diagnostic events and device context as a ZIP through Android sharing, including while offline.
- `app-preferences-backup.personalize` — Save and preview device preferences, including Activity display style (**Curated**, **Technical**, **Minimal**) and toggles (**Inline file diffs**, **Keep live thinking collapsed**, **Step timestamps**), **Subscriptions & usage cues** (composer quota cue mode, linear-time pace notch, low-credit floor, and postpaid daily soft target), plus **Routine Inbox** notification delivery.
- `app-preferences-backup.export` — Write the chosen backup through Android.
- `app-preferences-backup.restore` — Read back settings and credentials with explicit outcomes.

## How to get to it (user POV)

Open App settings from the drawer. Change theme, accent or text size. Under Voice, select a GPT-Live voice. Settings backups include this phone-owned choice. Tap the adjacent speaker for an offline preview. Use its export/restore controls to back up connections/preferences with an optional passphrase, then review a restore result.

Under **About → Diagnostic logs**, tap the Share icon. Wing prepares a ZIP,
then opens Android's share sheet so you can choose where to save or send it.
The icon shows progress until the share sheet settles. A failed export keeps
settings usable and offers the same action to retry. Leaving settings before
preparation completes cancels the pending share offer.

The ZIP includes retained connection/recovery events, lifecycle/network changes,
sanitized error traces, app and Android versions, network/VPN/DNS/MTU details,
power/background restrictions, memory/storage state and recent Android process
exit summaries. The manifest identifies unavailable sections and known dropped
records. Logs rotate within 2 MiB and survive restarts; their time span depends on
activity. Recording starts with the version that introduces this feature. Export
needs no server or ADB. Chats, credentials, request payloads, arbitrary exception
messages, raw logcat and server logs are excluded. Local network addresses and
connection/profile identifiers can be present.

Under **Open links in**, choose **Open in Wing** or **Open in external browser** for
regular web-link taps. Open in Wing is the initial choice. The saved choice
applies across connections and is included in settings backups. Use the
[link context menu](markdown.md#link-context-menu) to choose a destination
for one link.

Under Hermes, tap the compact Wing plugin card to open its unified single-screen manager. Its header shows the connected server, latest GitHub release badge, pulsating header Wing while refreshing or updating, Refresh action (plain icon without a duplicate spinner), and overflow menu (**Restart Hermes gateway**, **View plugin on GitHub**). Pull-to-refresh is also supported.

The top status banner summarizes enabled profiles and offers one primary update action strictly scoped to **enabled** profiles behind the latest release; verified disabled and uninstalled profiles are listed separately under **Not enabled** and are never modified by bulk updates, profiles whose status could not be read appear under **Could not check** with a per-row retry button, and profiles still being read appear under **Checking**. Each profile row shows its version, pin badge, exact failure/approval reason, or card-permission status directly on the screen—tapping any row expands its installed commit, activation guidance, and (for enabled profiles) its **Chat cards (forms & email drafts)** controls: a direct switch for the `wing_answers` toolset and an action to request `conversation.cards` permission in chat. A batch card-permission banner appears only when two or more enabled profiles are missing `conversation.cards`, and both single-profile and batch card actions confirm before opening a prepared request in chat.

Inventory loads in two phases (serialized `plugins.manage list` reads with a 60-second RPC timeout ordered enabled-first so Hermes's per-profile secret hydration lock and serial WebSocket lane never starve concurrent timeouts, followed by parallel HTTP config and toolset reads without blocking updates), with a short-TTL GitHub release cache bypassed by explicit Refresh and a connection-scoped warm snapshot on reopen.

When updating widens declared capabilities or hooks (such as v0.6.0 hooks), replaces pinned copies, or triggers a forceable caution security scan, Wing opens one review dialog displaying the exact affected profiles, capability/hook deltas, pin replacement notice, or scan findings with standard cancel/confirm actions. Confirmed capability updates resend with `accept_capabilities: true`; canceling leaves the affected rows highlighted for one-tap retry without forcing a full refresh. After installation, update or enablement, the profile result follows Hermes' activation receipt. Tools or instructions deferred to a new chat say so. A dashboard/Desktop dependency restart is identified separately. A gateway restart confirmation opens only when Hermes reports that gateway restart is required. Confirm sends one restart request; cancelling leaves **Gateway restart required** visible with its restart action. If Hermes holds the restart in a graceful drain while background work finishes, the manager shows the waiting count, remaining drain window and active work details with icon-only actions to check restart status or keep waiting in the background. A live activation does not open this confirmation. Missing activation outcomes remain unconfirmed with Refresh recovery.

Each inactive profile row has its own individual action icon: a power icon enables an installed, disabled copy without fetching or updating a release, and an install icon installs Wing into that specific profile. Current, card-ready enabled profiles show a quiet checkmark. Unknown or failed rows report their reason inline; another profile’s failure does not block a verified row. Refresh checks GitHub and backend inventory; if the GitHub check fails, its message distinguishes connection failure, timeout, request limits, HTTP refusal and invalid release information while keeping installed versions visible and enabling available. Without a connection, the section explains that Hermes is required.

Voice settings include the saved live conversation choice: ChatGPT subscription
or OpenAI API. The portable preferences include this choice; a changed value
applies to the next call and never changes an active call's billing mode.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/wing_plugin_settings_test.dart test/profile_plugins_session_test.dart
  flutter test --no-pub test/scheduled_task_investigation_test.dart --plain-name "cards permission opens"
  flutter test --no-pub test/app_preferences_schema_test.dart test/app_preferences_test.dart test/app_preferences_pending_authority_test.dart test/backup_restore_outcomes_test.dart test/config_backup_exact_credentials_test.dart
  flutter test --no-pub test/app_preferences_settings_test.dart test/app_preferences_composition_test.dart test/app_settings_design_test.dart test/config_backup_service_test.dart test/web_preview_test.dart test/activity_display_options_test.dart
  ```

  The link setting checks cover the popup below the row's trailing edge for
  either selected destination, held saves, recovery, app-wide dispatch, reopened
  preferences and backup round trips.

  Plugin cases hold a bulk update through writes and readback with one
  unavailable profile, then show that profile's error alongside successful
  outcomes for the others. Both themes and doubled text are covered.

- **Production activation:** the existing-server `v1-admin` suite drives App
  settings → Wing plugin → Profiles to install the immutable published release
  only in its isolated QA profile. It checks the consumed stock activation
  receipt, installed pin/version and visible guidance. It cancels any gateway
  restart confirmation, then removes the exact QA plugin and records confirmed
  cleanup. Run the command in the
  [plugin MCP recipe](administration-connectors.md#driving-it-with-wing-harnesses).

- **Diagnostic export:** verify retention, privacy, UI feedback and share lifetime:

  ```sh
  flutter test --no-pub test/diagnostic_export_test.dart test/connection_diagnostics_test.dart
  ./android/gradlew -p android :app:testDebugUnitTest --tests '*DiagnosticJournalTest' --no-daemon
  python3 scripts/test_native_diagnostics.py --output build/feature-verification/diagnostics-native
  ```

  The native driver owns an API36 emulator and disposable receiver. It drives
  the production offline settings control and real Android chooser, reads the
  ZIP under a separate app UID, restarts Wing and verifies retained incidents,
  snapshot sections, secret exclusion and staging cleanup.

- **Android `journeys`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py journeys --output build/feature-verification/app-preferences-backup
  ```

- **Android `backup`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py backup --output build/feature-verification/app-preferences-backup
  ```

## Gotchas

Backup contains sensitive connection material. Use only owned fixture data and retain exact credential semantics. Wrong passphrases and storage/provider failures must preserve the existing configuration.

Plugin installation uses the stock Hermes management API. Unpinned updates follow
their configured branch or catalog, which can lag behind GitHub releases. Moving
a pin requires Hermes’s forced reinstall: its confirmation explains that caution
scan warnings will be accepted, while dangerous code remains blocked. Approval
applies only to the displayed release and selected scope. Other scan/capability refusals remain
visible, with Hermes’s reason. An unavailable version is not treated as missing.
A lost update reply or unavailable readback requires Refresh before retrying.
Returning from the plugin page to App settings keeps the current operation and
its visible progress. Leaving App settings or replacing the backend stops
undispatched changes; a command already sent can finish on Hermes. Refresh after
returning to check it. New tools apply to new chats;
any required backend restart is shown in the profile result. Opening settings
never installs plugins or enables automatic updates.

Plugin check failures and unavailable app-version information use the shared
error treatment in Settings. The plugin manager and release links remain
available. The isolated package-read failure matrix is
`flutter test --no-pub test/installed_app_version_card_failure_test.dart`; it
keeps failed platform reads separate from successful reads cached by the package
metadata library.
