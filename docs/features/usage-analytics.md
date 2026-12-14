# Understand usage and cost

Choose an instance, profile set and time window, inspect token/model/cost totals, and recover one failed section while other received sections stay usable.

Feature ID: `usage-analytics`.

## Sub-features

- `usage-analytics.scope` — Select instance profile set and time window.
- `usage-analytics.live-quotas` — Switch between **Hermes** and **Providers** in Usage to inspect all four provider usage patterns (rolling windows, pooled accounts, plan allowances, prepaid credits/runway, and optional postpaid daily spend targets) with linear-time pace notches and `Checked HH:mm:ss` refresh confirmation.
- `usage-analytics.inspect` — Read usage and estimated cost breakdown.
- `usage-analytics.recover` — Refresh independent sections without losing valid data.

## How to get to it (user POV)

Choose Usage in the drawer. Change instance or the separate All/profile picker, choose a period, inspect Tokens/Cost and model breakdown on the **Hermes** tab or switch to **Providers** for live quotas and credits, then refresh.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/usage_analytics_session_test.dart test/analytics_content_test.dart test/models_dev_pricing_test.dart test/administration_usage_test.dart test/subscription_quota_test.dart test/subscription_quota_ui_test.dart
  ```

- **Android `journeys`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py journeys --output build/feature-verification/usage-analytics
  ```

## Gotchas

The analytics profile picker does not switch the chat workspace. API-equivalent cost is an estimate, not an invoice. Missing or incomplete sections must remain qualified.

Current plan allowance is separate from historical token/cost analytics. The
**Providers** tab loads stock `model/options` quotas lazily on selection (or
directly when opened from the Models sheet quota shortcut) without altering
usage history or implying an invoice amount. When the optional Wing Companion
plugin (`wing-hermes-plugin`) serves `GET /api/plugins/wing/quota-history/v1`
(silently skipped on 404/405 for vanilla Hermes), each quota or credit card
shows its 7-day trend frame — plotting the 7-day burn curve against the
linear-pace diagonal or 7-day credit drawdown once 2+ samples exist, a single
observed point at 1 sample, or a clean `Collecting` frame before samples land.

For the account report belonging to an open chat, use **Chat actions → Account
usage** or tap the optional composer quota pill, documented under
[model selection](model-selection.md). When the active chat matches a structured
provider card, that route renders the native Studio card cleanly (using
`session.account_usage` to enrich credit balances without dumping raw CLI/ASCII
lines inside the card), shows a separate Nous account in its own card when
present, and lists the profile's other subscriptions below. When no structured
card matches the chat's provider, it falls back to the raw `session.account_usage`
text report.

The **Usage by day** grid animates while its first calendar read is pending,
even when the totals are ready. With reduced motion, the grid stays static.
Refreshing a calendar that already has a result keeps it readable.

A failed chart or activity-calendar read shows recovery at that section. Other
sections and retained chart data stay usable; retained data keeps its freshness
qualification. `test/administration_usage_test.dart` checks initial failures,
retained-data errors and recovery in both themes and text sizes.
