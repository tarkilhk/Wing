# Choose a model and reasoning settings

Browse provider/model choices, inspect supplied settings, apply the intended change and handle its confirmation or rejection in the captured profile.

Feature ID: `model-selection`.

## Sub-features

- `model-selection.choose` — Browse and inspect supplied model options in Wing's dense `In`/`Out` pricing ledger (including `unreachable` provider cues and inline per-model `selection_warnings`), star phone-local **Favorites**, reuse **Recent** confirmed choices (last 5), see which row matches the **Profile default**, and jump to **Profile defaults & routing** from `More model options`. Routes already shown in **Favorites** or **Recent** are omitted from the catalog list below so each route appears once while browsing (and reappear in search results while filtering). Profile **Models and reasoning** organizes routing into four explicit scopes: **Profile default**, **Fallback chain**, **Delegation**, and **Helper models**.
- `model-selection.reasoning` — The picker, composer scrubber and profile
  defaults offer the levels declared for the selected model, including
  `persistent` reasoning strictly when `capabilities.persistent_reasoning` is
  true (cleared automatically when switching to unsupported routes) and honoring
  each model's `configured_effort` (`agent.reasoning_overrides`) by previewing it
  in the picker and omitting `reasoning` on `session.mutate` model switches
  unless the user explicitly edits effort. In the
  composer, tapping the reasoning badge opens a curved arc showing all offered
  levels for direct selection, while long-pressing and dragging scrubs along the
  fixed-landmark elastic circular arc with unidirectional particle feedback,
  live badge preview, and top-zone release-to-cancel (honoring reduced motion).
  Open catalog caches invalidate live on `model_catalog.changed`. When Hermes
  leaves the list unset, Wing offers its effort ladder (excluding `persistent`).
  Off follows the model's separate thinking toggle capability. Server default
  remains available in profile settings.
- `model-selection.apply` — Confirm the captured model and reasoning in one canonical mutation. While a turn is running, an accepted deferred choice appears as Next turn; the effective model remains unchanged until the server applies it. If a deferred switch triggers a server selection guard at the turn boundary (such as a large-context cache switch, cost, or data-policy warning), Wing presents the shared confirmation dialog in place (keeping it open with progress while confirming and showing failures inline for retry) and offers a tappable Confirm next turn cue; cancelling clears the pending choice and retains the committed model. Reopening the picker starts from the pending choice and dispatches the mutation if applied once idle or awaiting confirmation.
- `model-selection.reject` — Retain the previous setting after cancellation or rejection,
  and show the supplied managed-policy field and explanation. If the model was
  accepted but the separate Fast change was refused, identify that partial result.
- `model-selection.allowances` — Inspect supplied plan allowances and reset times, Large/Free labels and recommendations in server order. The optional composer quota pill shows the active chat route's tightest allowance/window or credit runway with a linear-time notch (configurable in App settings: Off, Near limit or fast pace, Always) and opens Account usage on tap; the Models sheet header includes an icon-only quota shortcut beside Close that opens Usage on the Providers tab for the chat's profile.
- `model-selection.prompt-cache` — Open the context ring for server-reported cache timing, confidence, tier coverage and exceptional warming behavior, separately from context occupancy.
- `model-selection.account-usage` — Open Account usage from Chat actions or the composer quota pill to read and refresh the provider report for this chat alongside the profile's live subscriptions. A signed-in Nous account remains separately identified when another provider serves the chat.

## How to get to it (user POV)

Tap the model icon and short model name in the composer (which displays the active model family's brand glyph, falling back to the provider mark or a chip icon), or open model settings for the selected profile. Choose provider/model and reasoning or fast settings, then apply or cancel the pending choice.

For a current chat's account report, open **Chat actions → Account usage**.

The page opens immediately with a header Wing while the read is pending. Refresh
retains the report; a failed read offers one contained Retry and qualifies any
retained report. Retry keeps the failure visible until a successful read.
Back remains available while a read is held. Route, runtime or reconnect updates
on the same chat follow the live chat and refresh automatically without forcing
a reopen; a deferred Next turn model alone does not change the currently
effective route. Only leaving the chat or profile retires the visit.

The model chooser's **About** icon still shows supplied usage for pooled accounts
and other providers you are considering. That profile-wide information is
separate from the credential serving the current chat. Model-specific plan
allowances remain beside the choices they apply to.

A failed model catalog with no choices offers one contained icon-only Retry. Its pending read uses the existing loading cue. Read-error copy does not repeat the action name; write conflicts and uncertain saves retain their specific recovery instructions.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/model_chooser_test.dart test/profile_model_edit_session_test.dart test/chat_model_confirmation_test.dart test/profile_intelligence_test.dart
  flutter test --no-pub test/chat_intelligence_picker_test.dart test/profile_model_defaults_session_test.dart test/profile_model_catalog_test.dart
  ```

- **Current-chat account report:** focused host checks cover exact profile/runtime
  scope, late results and errors, effective versus deferred choices, authority
  gaps, empty reports and contained retry through the production menu.

  ```sh
  flutter test --no-pub test/chat_account_usage_test.dart test/chat_account_usage_screen_test.dart test/subscription_quota_test.dart test/subscription_quota_ui_test.dart
  python3 scripts/test_journeys.py --case 'current chat account usage preserves route ownership through refresh and departure' --capture-frames --output build/feature-verification/account-usage
  ```

  The named Android journey opens the real Chat actions menu, holds the initial
  read, refresh and retry, checks retained success/failure reports and leaves
  during a held read in both themes and standard/enlarged text. These are
  isolated provider-report fixtures, not live account or inference evidence.

- **Android `journeys`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py journeys --output build/feature-verification/model-selection
  ```

- **Prompt-cache details:** the host cases cover independent cache/occupancy parsing,
  live-read ordering, route/compression/runtime retirement and retained failures.

  ```sh
  flutter test --no-pub test/context_ring_test.dart test/profile_context_usage_test.dart
  python3 scripts/test_journeys.py --case 'draft model slash find outputs and context use the production chat' --capture-frames --output build/feature-verification/prompt-cache
  ```

  The named Android case waits for the native keyboard at extra-large text,
  opens the production ring over a held report, and checks that the report and
  Close remain reachable and the draft stays focused. The host suites cover
  report values, failed reads, Retry and departure. Provider cache retention
  requires the real-backend recipe.

For real-backend Android verification, use the focused `additions` suite in the
[existing production gateway recipe](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway).
It requires isolated QA mutations and the stated provider prerequisites.

## Gotchas

Prompt-cache dates are the server's reported bounds in UTC, not a live warmth
prediction. Passing the guaranteed deadline alone does not establish expiry;
a missing upper bound leaves expiry unknown. Confidence remains Proven,
Declared, Assumed or Unknown. Cache refreshed is the server event time, not the
latest Wing fetch. Missing cache data or warming flags do not mean cold or
warming enabled. Cache reports remain available when context occupancy is
unknown; successful empty reports clear earlier facts, while failed reads retain
them with Retry. Applied model/provider changes and compression retire earlier
reports; deferred Next turn selection alone does not. Wing adds no warming,
compression or spending policy.

Account usage preserves Hermes's provider report as text. It does not infer
gauges, remaining limits or sign-in status from formatted or missing lines.
The optional structured Nous dollar view is not rendered a second time.
An empty report means no limits were reported; it does not mean unlimited usage
or a signed-out account. This report is separate from model-choice allowances
and historical token/cost analytics. Wing adds no top-up or spending action.

Free models do not inherit paid-model limits. Subscription-billed models also
remain exempt from window allowances, but do not carry a Free label.
The context-ring detail marks a server-confirmed configured maximum as pinned;
estimated token occupancy is a separate fact. Missing plan data is unknown;
Wing neither invents availability nor enables credit spending. A structured
allowance failure can open the picker or select a supplied alternative through
the normal confirmation flow, retaining the draft without resending it.
`profile_model_catalog_test.dart` covers plan decoding and exact-route scope;
`turn_failure_test.dart` covers held, failed and duplicate recovery actions.

Conversation model changes and profile defaults have different scopes. A selected picker row is not a confirmed backend change; handle an explicit confirmation or rejection.

An effort already observed on a chat stays visible when its model offers
different choices. Switching to a model with a narrower ladder leaves an
incompatible inherited effort to Hermes. Choose one of the offered levels to
set it explicitly. The picker and controller suites check a declared subset,
an unchanged observed level and dispatch with an unsupported new level.

In a conversation, open More model options → Use profile default to remove the
conversation's explicit model selection. Hermes resolves the current profile
default; the action retains history, draft, reasoning and fast settings and does
not edit the profile default. A running turn keeps its current model while the
resolved default is shown as Next turn. Rejection leaves the picker open.

For authorized Android + production acceptance, use the `sessions` suite in the
[existing-gateway journey](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway).
It verifies real batch answers and a distinct model reset in owned QA chats.

The same existing-gateway recipe’s `context` suite verifies a configured maximum
with actual provider usage and the context detail’s visible pinned label.
