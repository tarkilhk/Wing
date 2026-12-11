# Personalize and back up Wing

Change appearance or device preferences, export connections and settings, then restore them with the intended passphrase and credential retention.

Feature ID: `app-preferences-backup`.

## Sub-features

- `app-preferences-backup.wing-plugin` — See the latest GitHub release and each backend profile’s installed Wing plugin version. Install, update and enable Wing in one profile or across all profiles through Hermes. See how many profiles grant conversation.cards, ask default to set up profiles with missing grants, and enable the answers toolset for an individual profile.
- `app-preferences-backup.diagnostics` — Export recent local diagnostic events and device context as a ZIP through Android sharing, including while offline.
- `app-preferences-backup.personalize` — Save and preview device preferences, including Activity display style (**Curated**, **Technical**, **Minimal**) and toggles (**Inline file diffs**, **Keep live thinking collapsed**, **Step timestamps**) plus **Routine Inbox** notification delivery.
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

Under Hermes, tap the compact Wing plugin card to open its dedicated page. It
explains the optional server plugin and links to its GitHub repository. Below
that, it shows the connected server, installed versions, latest GitHub release
and overall status. Open Profiles for individual versions, enablement and operation results.
The Wing plugin overview shows how many profiles grant permission to post cards. Its chat icon opens a prepared request in **default** to install or update Wing, enable the answers toolset and grant cards permission in the profiles with verified missing grants. Unchecked profiles are shown separately and excluded. Review the named targets and send the request. Refresh or reopen the manager to read back the grants.

For an enabled Wing plugin 0.5.0 or later, **Interactive cards** shows whether the answers toolset is on and whether the profile grants permission to post cards. Tap the power icon to enable the toolset. If consent is missing, tap the chat icon to open a prepared request in that profile. Sending it authorizes Hermes to run its local interactive CLI for the cards permission. Reopen Profiles to read back the grant. An unavailable check offers a refresh.

After installation, update or enablement, the profile result follows Hermes'
activation receipt. Tools or instructions deferred to a new chat say so. A
dashboard/Desktop dependency restart is identified separately. A gateway restart
confirmation opens only when Hermes reports that gateway restart is required.
Confirm sends one restart request; cancelling leaves **Gateway restart required**
visible with its restart action. If Hermes holds the restart in a graceful drain
while background work finishes, the manager shows the waiting count, remaining
drain window and active work details with icon-only actions to check restart
status or keep waiting in the background. A live activation does not open this confirmation.
Missing activation outcomes remain unconfirmed with Refresh recovery. The manager
also provides a manual gateway restart icon.

Each profile row has its own action icon. A power icon enables an installed,
disabled copy without fetching or updating a release. Otherwise, the install/update
icon installs missing Wing copies or updates older ones. Current enabled
profiles have a disabled action. Unknown or failed rows need Refresh; another
profile’s failure does not block a verified row.
Refresh checks GitHub and backend inventory. If the GitHub check fails, its
message distinguishes connection failure, timeout, request limits, HTTP refusal
and invalid release information. Installed versions remain visible; enabling an
installed copy remains available, while installs and updates wait for a successful
check. The icon-only
Install or update Wing in all profiles action installs missing copies from
[tarkilhk/wing-hermes-plugin](https://github.com/tarkilhk/wing-hermes-plugin), updates
older copies, and enables Wing where disabled. Missing copies install at the
commit resolved from the published stable release tag. GitHub's release branch
name does not invalidate that release. For pinned copies, review the inline replacement explanation and
confirm to move them to that exact commit. The review and footer identify the
selected profile or the all-profile scope. Cancel sends no changes.
Each profile keeps its own outcome; one failure does not hide other successes.
An unreadable profile does not hide bulk maintenance while another profile needs
work. The batch rechecks each profile and reports its result independently.
Without a connection, the section explains that Hermes is required.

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
