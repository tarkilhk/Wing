# Navigate and resume work

Open Wing, choose Chats or a launcher shortcut, enter a conversation, then return or reopen it with the draft retained.

Feature ID: `app-shell`.

## Sub-features

- `app-shell.enter` — Open the intended workspace.
  The first workspace frame remains independent of Recents preparation. Once
  initialization completes, its shared catalog warms quietly for later entry.
  The active profile also prepares [Connections](administration-connectors.md)
  after the workspace paints. Chat remains usable during a slow read. Returning
  to the app reuses successful reads for 30 minutes and rechecks older data
  without polling in the background.
- `app-shell.return` — Return to its canonical list.
- `app-shell.restore` — Reopen with the separate draft retained. Passive Recents previews keep refused prompts and their explanations through the shared conversation renderer.

## How to get to it (user POV)

Open the navigation drawer and choose **Chats**, **Groups**, **Bots**, or another destination; enter a chat and choose Chats again. Also use the Android launcher Quick Chat, Recents and Search chats shortcuts. Customize which optional destinations appear and drag their order within each section under **App settings → Navigation menu** (`Chats`, `Fleet`, and `App settings` stay pinned; hiding a menu entry only hides its drawer/rail shortcut while notifications and deep links still open normally).

Choose **Hermes health** in the navigation drawer to review unresolved issues in
its **Alerts** section. The [Alerts recipe](health-alerts.md) covers this entry,
its empty state and the settings shortcut. Subtle count badges appear on
**Recents** (unread Inbox items) and **Hermes health** (alert groups that need
attention; hidden once all alerts are acknowledged or snoozed) in the navigation
drawer and wide navigation rail.

On tablets and Samsung DeX freeform windows (`>= 840dp`), Wing adapts to a
persistent framed desktop shell (`AdaptiveDesktopFrame`) with a slim bottom
status strip, hides redundant modal-drawer hamburger triggers, and shows a
persistent navigation rail (`72dp` icon-only at `840..1199dp`, expandable
`220dp` labeled sidebar with bottom-pinned Health/Analytics/Administration/
Fleet/Settings utilities at `>= 1200dp`, toggled via `Ctrl+B` or the rail
button). **Recents**, **Chats**, **Fleet**, **Administration**,
**Library**, **Routines**, and **Bots** render two-pane layouts at `840..1199dp`,
with compact selectable desktop Recents rows, centered quick-compose when no
thread is open, and a `760dp` centered reading/composer measure. At `>= 1200dp`,
**Chats & Recents** remain a clean two-pane list-detail workspace (chat tools
live in **Chat actions** `⋮` and the composer/live-work dock), while other
primary workspaces adapt to a three-pane layout with a toggleable docked right
inspector (`Ctrl+.` or the icon-only header toggle):
- **Routines:** **Schedule & run** inspector with selected-run execution trace
  (agent session tool steps or script output preview) and quick actions.
- **Library:** Collections/profile facets + docked **Item preview** for the
  selected File, Image, or Link.
- **Agents:** **Live & routines** (per-agent scheduled routines with live switches,
  agent screen, and profile summary).
- **Groups:** **Group activity** (members jump list opening the selected agent
  in **Agents**).
- **Fleet:** First-class **Restart Hermes gateway** (with confirmation and
  graceful-drain status on both mobile and DeX Fleet) plus docked **Resources &
  server** telemetry, versions, and status.
- **Hermes health:** Docked **Telemetry & recovery** (live host meters, runtime
  summary, and recovery shortcuts).
- **Administration:** Outward-opening Level 1 (`264dp`) → Level 2 (`288dp` for
  multi-item sections such as Behavior) → Level 3 workspace plus a toggleable
  offline **Hermes guide** right pane (`config.yaml` keys, gotchas, copyable
  snippets, and Ask Hermes).
- **Usage:** Scope & peak-day sidebar (`Hermes` | `Providers` view toggle) +
  docked **Day / Period insights** (token composition and cache efficiency).
- **App settings:** Category sidebar preserving all Wing settings cards + docked
  **Live preview** reacting immediately to theme, accent, and text scale.

Hardware keyboard shortcuts include `Ctrl+K`, `Ctrl+N`, `Ctrl+B`, `Ctrl+.`,
`Esc`, `Ctrl+1..9`, and `Enter` = newline / `Ctrl+Enter` = send in the composer.

## Driving it with Wing harnesses

- Run `flutter test --no-pub test/connection_suggestions_test.dart --plain-name 'startup warms'` to check startup with a held catalog, changing profile and returning to the foreground.

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/app_shell_navigation_test.dart test/navigation_menu_preferences_test.dart test/android_launch_intent_service_test.dart
  flutter test --no-pub test/profile_recents_visibility_test.dart
  ```

- **Android `journeys`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py journeys --output build/feature-verification/app-shell
  ```

The passive refusal preview and its excerpt use:

```sh
flutter test --no-pub test/recent_conversation_switcher_test.dart --plain-name 'passive Recents preserves refused'
flutter test --no-pub test/profile_recents_test.dart --plain-name 'message excerpts keep'
```

These fixtures render both themes at normal and doubled text without acquiring
message actions or a live runtime. See [conversation](conversation.md#gotchas) for
the connected refusal/reopening recipe.

## Gotchas

Opening a chat is not permission to mark its messages read. Drawer return keeps the unsent draft.
