# Connect apps and configure MCP connectors

Open a connector, edit its configuration or complete its authorization, save for the captured profile, and recover or cancel setup.

Open an app in Connections to manage its accounts. Each account keeps its own name and identity.

Feature ID: `administration-connectors`.

## Sub-features

- `administration-connectors.suggestions` — Find a task, connect any missing app
  and start an editable draft in a fresh chat for the selected profile.
- `administration-connectors.received-request` — Resolve a received conversation
  connection request with browser authorization (calling stock `connection.sign_in`
  with Wing's phone-loopback redirect URI for in-chat MCP OAuth rows—including
  when `connect_url` is omitted on private hosts—and relaying callbacks via
  `mcp.servers.oauth.callback`, with `-32601` fallback to `connect_url` on older
  servers), explicit MCP enable, install,
  update (showing old→new `previous_target` diffs and settled `tool_count`),
  disable, or remove consent, in-chat `plugin`/`skill` catalog install/skip
  cards, per-target Skip and Retry, Check status, and Close. Canonical
  snapshots clear requests no longer pending.
- `administration-connectors.runtime` — Read cached runtime/authentication state
  without probing or launching a connector; retain explicit-test provenance.
- `administration-connectors.configure` — Edit the captured connector.
- `administration-connectors.tool-access` — Choose the MCP tools a profile can use from a config-owned or plugin-provided connector.
- `administration-connectors.authorize` — Complete or cancel its access flow inline on the connector detail screen. After a failed MCP sign-in, check whether Hermes still has a sign-in stored. This cannot establish whose account it is or whether it works. Keep it or confirm **Sign out** to remove credentials for this profile. Configuration stays intact and existing connections may continue.
- `administration-connectors.recover` — Reconnect or retry without a stale setup taking over.
- `administration-connectors.hosted-accounts` — Browse hosted apps; connect, name,
  reconnect or remove an exact account, and toggle per-agent app availability
  (`connectors.list` + `connectors.policy.set` with `expected_revision` conflict
  handling). Authorization progress follows the server
  operation, and an uncertain write requires refreshing accounts before retry.

## How to get to it (user POV)

Open MCP connectors from Hermes administration or Bot settings. Choose a connector, inspect setup or access, edit supported configuration, and complete its sign-in or reconnection.

Connector rows and details show cached runtime status separately from the explicit
Test connection result. Sign in again identifies a cached authentication problem;
the existing sign-in action supports HTTP OAuth connectors from configuration or plugins
and becomes the primary detail action while cached runtime reports sign-in required.
When a connector has a cached runtime failure or sign-in warning, a passing
**Test connection** reconciles that profile’s live MCP runtime on Hermes
(`reload.mcp`) and refreshes cached status so confirmed recovery clears the
runtime error and its Health alert. An approved inline OAuth **Sign in**
and explicit **Reconnect MCP tools** also reconcile that profile’s MCP runtime
and refresh cached status on the same detail screen. If Hermes still reports a failure after
reconciliation, the runtime error and alert remain visible truthfully.
Pull-to-refresh reads configuration and cached status with visible progress.
A status-read failure keeps the last cached observation with an unavailable notice.
An open connector list or detail follows shared status updates, including the
existing automatic recovery checks. Recovery replaces the old failure in place;
leaving the screen or manually refreshing is not required.

The enable switch saves the captured profile's connector setting and reloads
its MCP tools before accepting another toggle. The header shows progress through
the save, reload and readback. A reload failure reports the saved setting and
allows recovery from the confirmed configuration.

Open **Tool access** on a connector's detail page to inspect its tools. For a
config-owned or plugin-provided connector, use **All tools**
to include current and future tools from the connector, or **Selected tools**
to choose individual tools. Search by name or description and use the allowed-only
filter to review the selection. Plugin-provided definitions remain owned by their
plugin, while the profile can change enabled state, tool access and OAuth sign-in.
Their Remove connector action stays unavailable. A profile with zero selected native tools keeps
an empty allowlist. Save checks the target and its current filter. If either has
changed, review the latest settings with your draft still in place. Use
**Reconnect MCP tools** to apply a saved policy to existing chats.

Open **Connections** directly below search in Administration. **All** organizes
your profile into uniform sections: **Needs attention** first (expired OAuth,
incomplete API keys — collapsed once per provider with self-owned vs
shared-with-default attribution and preflight-checked confirmed removal against
their owning profile — failing MCP, or pending apps), the illustrated **Ready to
try** carousel, **AI providers** (connected OAuth plans with inline quota bars
alongside configured API-key providers; on non-`default` profiles, inherited
OAuth providers and shared-with-`default` incomplete keys use a 7/9 dashed card
outline with origin labels and can be toggled on/off via the subheader **Hide
inherited** / **\<profile\> only** chip while keeping Hosted apps visible), **Apps** (connected apps with
per-agent switches), **Messaging** (active channels as full-width cards), and
**MCP & Tool keys** (configured MCP servers and stored tool keys). Every
category header uses **See all** to open its dedicated tab, summarizes
available additions in a muted subtitle when populated, and renders one compact
**Add …** card only when that category has no connected items yet.
Use the single-row filter strip (**All**, **Providers**, **Apps**, **Messaging**,
**MCP & Tools**, and **Needs attention** when active) to focus any category, or
use live search to find configured and available providers, apps, channels,
tools, and ideas from one field. Use the always-floating bottom-right **`+` /
`Key+`** button to paste an API key with prefix detection or jump to any
connection type.
Wing prepares connection counts for the active profile after the workspace
appears. Reopening within 30 minutes uses the latest results from that server
and profile. Older results stay visible while Wing checks for changes.
Pull-to-refresh checks immediately. You can open a provider or an available app
while other sources are loading.
Tap a provider in **All** or **Providers** to open its account or API-key editor
directly (including collapsible per-provider **Backup keys** rotation inside
each model provider's key editor). Back returns to the same Connections view.
Opening a category view from **All** (via **See all**, an empty **Add …** card,
the filter strip, or the `+` sheet) resets scroll to the top of that view, and
**Back** (header arrow or Android system back) returns to the **All** overview
before leaving **Connections**; direct category entries (such as **Providers &
keys**, Model defaults, or Health alerts) return straight to their caller on
**Back**.
DM pairing loads when you open **Messaging**. Returning from an editor updates
the affected list.
Hosted app accounts live under **Apps** (connected apps + compact 2-column
available catalog, and **Manage capabilities** in Skills and tools), OAuth and
API-key providers under **Providers**, MCP servers and tool keys under **MCP &
Tools** (with **MCP connectors** for adding and configuring servers), and live
chat-platform channels plus embedded **DM pairing & access** under
**Messaging**.
Tapping a messaging channel opens its configuration page with live status, home
channel, enable toggle, one-tap connection test, and environment variables.

In **All** or **Apps**, swipe through up to four illustrated ideas. Use the
grid icon to browse more when available, or search by task or app. Bot settings
→ **Connections** has the same suggestions. Ready ideas appear first, followed
by ideas that need another connection. Tap an idea to see the prompt and apps.
Choose a missing app to open its accounts, then return to the idea. **Open in
chat** creates a new draft for this profile. Edit the draft and send it when
ready.

Workout ideas such as **Plan a weekend run** need Google Calendar in the
catalog and an allowed workout tool discovered by a successful **Test
connection** on this profile. Wing keeps that result in memory. Browsing ideas
doesn't run a test, read your activity or call a model.

For hosted apps, choose the add-link action beside an app, give the account a
name, then open its authorization link. Use Check authorization to read the
result. Each account has separate rename, reconnect and remove actions. Profile
sign-in opens the existing provider-account editor; merely opening Connections
never creates an account.

A conversation shows Connect apps or MCP setup beside its other pending input.
Open the sign-in icon for a named account or MCP server when the browser link is
ready. Return to Wing to see Hermes' result or use Check connection status
under More connection actions. Directory requests open Connected apps with
suggested apps first.

For a pending MCP approval, the power icon enables the named server and the
download icon installs it. Enable shows progress immediately and reports
Enabled once Hermes confirms the change. Review the server-scrubbed command or remote address,
working directory and environment-variable names before approving. If Hermes
requests install credentials, enter them in the card and confirm. Wing sends the
entered values to Hermes and keeps the draft on the current screen. More
connection actions offers Skip for each eligible target. Retry appears on a
failed or expired target. The cross closes the request and returns the
results so far to Hermes. Pending targets remain unapproved.

## Driving it with Wing harnesses

Run `flutter test --no-pub -j 2 test/mcp_oauth_test.dart test/administration_mcp_test.dart` for failed account changes, stored sign-in uncertainty and explicit sign-out.

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/connection_suggestions_test.dart
  flutter test --no-pub test/profile_connectors_session_test.dart test/administration_mcp_test.dart test/studio_selection_test.dart test/mcp_setup_test.dart test/mcp_oauth_test.dart test/administration_connector_health_test.dart test/connector_runtime_test.dart test/connectors_view_dependency_guard_test.dart
  flutter test --no-pub test/hosted_connector_accounts_session_test.dart test/upstream_capabilities_ui_test.dart test/hosted_connection_request_test.dart
  ```

- **Loading** — Run `flutter test --no-pub test/app_connections_test.dart test/messaging_platforms_and_connections_test.dart`.
  Check first-frame counts, shared in-flight requests, fresh reopen without
  network reads, profile isolation, expired data, retry and late pre-edit results.
  The timing tests replay independent response delays and check when the first
  provider and app idea become usable. The messaging test checks that DM pairing
  waits until the filter opens.
- **Ideas** — The host tests exercise search, setup and return at normal and
  double text size in both themes. They check that a fresh chat contains the
  exact draft on the captured profile without submitting it. They also cover
  failed refresh, account replacement and a changed MCP tool policy.

- **Device/external entry:** follow the user path on an authorized instance and capture its trigger/result. The host command does not establish that boundary. Report the attempted route and any missing driver or prerequisite.

- **Production plugin MCP controls:** the existing-server `v1-admin` suite creates
  its own stock-catalog plugin in the isolated QA profile, drives enable/disable
  and a nonempty discovered-tool selection, confirms the access override, then
  removes that exact plugin with a cleanup manifest. It never invokes credited
  analysis tools. Complete vendor OAuth approval separately with an eligible
  account; this suite does not claim that boundary.

  ```sh
  python3 scripts/test_existing_hermes_next.py --url http://GATEWAY:PORT --login-file /private/login.json --suite v1-admin --output build/feature-verification/prod-v1-admin-UNIQUE
  ```

- **Android administration:** `python3 scripts/test_nightly_native.py administration --output build/feature-verification/administration-connectors`
  includes the named Connected apps draft/failure/retry journey and received
  conversation request and MCP enable journeys at both text scales and themes
  using isolated fixtures. It verifies the production controls, exact-account
  save, exact-target consent and recovery. External vendor authorization needs
  the separate authorized instance entry.

## Gotchas

A connector test may launch its configured program. External authorization requires a real configured account; host OAuth tests do not certify that service.

Hosted connector accounts and MCP server configuration are different inventories.
Tool access can reuse live tool inventory when opened. Review latest settings
runs a fresh discovery. Save checks for changes since the editor opened,
uses the connector policy endpoint and reads back the effective filter.
Plugin access saves use Hermes' `plugins.mcp_tools` override without copying or
editing the plugin definition. A replacement plugin owner or changed effective
definition requires reviewing the latest settings before saving. Managed-policy
refusals retain the draft and Hermes' recovery message.
A concurrent change can still land between the pre-save check and the write.
Use Reconnect MCP tools to apply the saved filter to existing chats.

An expired authorization is not an account deletion. A replaced account remains
visible but cannot be reconnected. A lost mutation response never authorizes an
automatic retry, and changing the selected profile never redirects a pending
operation into the new profile.

Confirmed connector inventories are shared with Health alerts. Removing or
disabling a failed connector clears its alert target on successful readback;
other failed connectors remain actionable. An unavailable readback retains the
last known issue until a subsequent inventory check confirms removal.
**Test connection** on the connector detail page and the Health check both
request a fresh probe. They update the same failed-test finding. A passing
retest clears the failed-test finding without adding a resolved-history section
to Hermes health.

Cached runtime state is scoped by the gateway's available profile runtime. Not
loaded does not mean failed, and ready-on-first-use does not mean a connection
test passed. Cached reads never initiate a test or authorization and do not infer
local versus remote from the transport name. Host runtime tests exercise the real
connector list/detail controls, held refresh, unavailable status and recovery in
both themes at normal/enlarged text, plus cross-profile alert recovery.
The automatic-runtime-recovery cases keep the list or detail open while the
15-second alert watcher refreshes, hold the read, then verify both the rendered
recovery and removal of the saved runtime incident without a user refresh.
They repeat recovery through foreground resume while keeping that same page open.

Cached status belongs to the configured connector's exact source and plugin owner,
not just its name. A late observation for a replaced same-name connector cannot
appear as the replacement's status or raise/clear its runtime Health incident.

For cached connector observations through Android connected to an existing production gateway,
use the [selected Hermes production recipe](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway).
Its named outcomes and stated prerequisites distinguish real production actions
from fixture recovery coverage.
