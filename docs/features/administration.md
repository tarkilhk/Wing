# Navigate and recover administration

Open the intended instance or profile administration area, inspect its data and retry a failed operation with the captured scope retained.

Feature ID: `administration`.

## Sub-features

- `administration.scope` — Open the selected instance and profile.
- `administration.navigate` — Reach a supported editor.
- `administration.recover` — Keep received data readable after failure.

## How to get to it (user POV)

Choose Hermes administration from the drawer or open Bot settings for a chosen bot. **Connections** is the prominent hero card directly under search, displaying observed brand badges and summary counts for the selected profile's providers, apps, messaging channels and MCP connectors (or category chips when none are configured yet). Operational attention banners appear below **Connections** when provider access or enabled tools need attention, followed by **Agent setup** (**Models and reasoning**, **Identity**, **Memory**, **Behavior**) and **Capabilities** (**Skills and tools**, **Agent plugins**). Scheduled tasks live in the navigation drawer's **Routines** view and remain reachable from Administration search (and Hermes health alert recovery). Select the intended profile and open an editor or diagnostic destination; return and retry a failed read.

Read failures with an available retry place a single icon-only recovery action inside the notice. Fallback-model reloads show the header Wing until settlement and block repeat reads. The administration fallback suite holds the request through repeated failure and success.

The selected profile’s model, skill, tool, sign-in and MCP summaries reuse
results up to 30 minutes old when you open Administration or switch back to a
cached profile. Selecting a profile chip in Administration switches the screen
immediately without waiting on or changing the active chat workspace profile,
showing the shared header Wing and pulsing skeleton placeholders while uncached sections
load. Pull-to-refresh (or the wide-layout **Refresh administration** button) requests an
update with the header Wing over retained content. Health checks remain separate.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/profile_overview_session_test.dart test/profile_overview_access_boundary_test.dart test/app_connections_test.dart
  flutter test --no-pub test/administration_health_test.dart test/server_connection_label_test.dart test/administration_transport_test.dart test/administration_navigation_test.dart test/administration_recovery_test.dart
  ```

- **Android `administration`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py administration --output build/feature-verification/administration
  ```

## Gotchas

Selecting a profile in Administration or Bot settings does not switch the chat workspace profile. Refresh reads configuration; it does not run every diagnostic or tool.

Health uses the connection owner's observed chat endpoint support. A reachable
standalone Dashboard remains a failed connection finding even when provider
configuration is healthy; HTTP success cannot clear it. The shared header LED
shows **Chat address needs changing**, and its details explain the address repair.
