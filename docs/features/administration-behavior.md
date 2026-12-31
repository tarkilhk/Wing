# Edit bot identity and behaviour

Edit instructions, identity or settings, review a conflict, and save only intended changes while retaining the draft after failure.

Feature ID: `administration-behavior`.

## Sub-features

- `administration-behavior.draft` — Edit identity instructions (`SOUL.md` & description) or auto-saving profile settings.
- `administration-behavior.conflict` — Compare current and edited values when another client changes the same field.
- `administration-behavior.save` — Auto-save profile settings (immediately for toggles and choices; debounced with flush-on-Back for text/numeric fields; pulsing header Wing during writes, inline retry on refusal) and confirm Identity edits while retaining failed drafts.
- `administration-behavior.refusal` — Read the server's refusal while keeping the
  settings draft editable. An uncertain write remains blocked pending readback.
- `administration-behavior.prepared-compression` — Explicitly enable or disable
  preparing a compression summary ahead of need. The stock default remains off.
- `administration-behavior.subagent-route` — Choose the default provider/model for
  new delegated agents, or inherit their parent's route, with one confirmed save.

## How to get to it (user POV)

Open Settings or Identity for the selected profile in Hermes administration or Bot settings. Profile settings pages (**Live voice (GPT-Live)**, **Speech defaults**, **Execution**, **Approval policy**, **Compression**, **Reach and recovery**, **Reasoning and speed**, and **Memory settings**) save automatically—toggles and choices immediately, text and numeric inputs after a short pause or on Back—using the header Wing while writing and pausing with inline recovery on validation errors, conflicts, refusals or uncertain writes. Identity (`SOUL.md` and description) and Memory provider configuration keep explicit Save and Close.

Maximum turns and Subagent iterations accept `0` for unlimited. Negative values
also have Hermes's unlimited meaning. Other execution limits keep their own
documented bounds.

Open Behavior → Compression for Prepare compression ahead. It can reduce pauses,
but a prepared summary may consume tokens even if it is discarded.

Open Models and reasoning → Subagent model to choose a route through the shared
model picker. Selecting a catalog model or Inherit parent model clears a previous
direct endpoint, key and protocol together on Save. Auxiliary helper models are
separate. Existing subagents keep their current route.

Identity read recovery retains the editable draft and shows the header Wing until settlement. The failure explains what could not be read; its icon-only Retry supplies the action. `test/profile_identity_view_test.dart` holds a retry through failure and success while checking the draft remains intact.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/settings_edit_session_test.dart test/settings_edit_lifetime_test.dart test/profile_identity_edit_session_test.dart
  flutter test --no-pub test/delegation_model_session_test.dart test/upstream_capabilities_ui_test.dart
  flutter test --no-pub test/settings_owned_transport_test.dart test/administration_screens_test.dart
  ```

  Execution-limit cases auto-save and reopen zero/negative unlimited values. The
  settings header Wing stays visible through a held zero-limit auto-save in both
  themes at normal and doubled text while controls remain editable.

- **Android `administration`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py administration --output build/feature-verification/administration-behavior
  ```

## Gotchas

Unsaved text is local to the editor. Refresh, save/readback and another client changing the same field are distinct transitions. Back on an auto-saving settings page flushes pending valid edits before closing and asks before discarding only if a draft is invalid, conflicted, refused or uncertain; Identity retains explicit Save and Close.

A definite validation, origin, conflict or administrator-policy refusal displays
Hermes' safe explanation and allows an explicit corrected save. A timeout,
disconnect or failed readback cannot establish whether the write applied; refresh
and review the current values before another save. The HTTP refusal does not
always identify its policy category, so Wing does not invent a lock indicator.

The subagent editor treats provider, model and direct endpoint fields as one
route for conflict checking. Keep my choice explicitly rebases that route;
Use current route discards the local route and reads the current configuration.
Neither choice displays endpoint credentials.

For settings save and readback through Android connected to an existing production gateway,
use the [selected Hermes production recipe](multi-surface-journeys.md#selected-hermes-features-on-an-existing-production-gateway).
Its named outcomes and stated prerequisites distinguish real production actions
from fixture recovery coverage.
