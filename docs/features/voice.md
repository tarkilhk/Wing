# Voice conversations, dictation and replies

Choose device or Hermes processing, dictate into an editable draft and play a reply; cancel, recover a missing capability or failure, and prevent capture/playback conflicts.

Feature ID: `voice`.

## Sub-features

- `voice.live` — Start a stock Hermes GPT-Live call (ChatGPT subscription, OpenAI API key, or paid Nous credits according to the profile's `voice.gpt_live.auth`) in the current chat and keep an elevated compact call card above navigation. Show the negotiated lane/model and live elapsed duration (with a metered API-only spend estimate when on an OpenAI API key, and no dollar estimate on ChatGPT subscription or Nous). When a `gpt-live-1.2` non-Nous call negotiates H.264 video, expose mutually exclusive icon-only camera and screen-share toggles on the call card (plus front/rear camera switch and collapsible local preview for camera, and a compact sharing banner + notification **Stop sharing** action + Android 14+ fresh `MediaProjection` consent, dynamic `mediaProjection` FGS promotion/demotion, and OS revocation recovery for screen sharing). Camera pauses automatically on background or screen lock while screen sharing remains live across app switches; stopping video queues a silent video-off context note on user speech; active camera and screen-share seconds combine into unified `videoSeconds` and blended `$0.05`/`$0.07` API spend. Mute, change audio routing, end voice and continue under lock. Show a dismissible notice when Hermes `auto` auth falls back to another credential, and release Nous-gateway sessions on hang-up. Entering another chat or group reveals captions and Return to voice chat in its lower row; returning hides them and resets captions off. Captions scroll within two lines without enlarging the normal control row.
- `voice.transcript` — Read both spoken sides in the original chat during and after a call. Local voice rows are labelled “Not saved to Hermes”, support Copy, and last until Wing restarts. They do not submit work. Hermes replies to voice-submitted tasks are collapsed under “Hermes task details”, with native actions inside.
- `voice.live-work` — Delegate once into the original chat across both GPT-Live wire dialects (`frameless_bidi` for ChatGPT subscription and `session.*` for OpenAI API / Nous); send recent spoken context with new work through Hermes’s native voice surface; match replies to their work admission and provider delegation. Interrupt speech independently of work.
- `voice.dictate` — Finish or cancel into the correct draft. Empty recordings or no recognized speech show a transient amber capsule beside the microphone without changing the draft. Permission and capture failures retain local recovery.
- `voice.speak` — Start stop or interrupt reply playback.
- `voice.recover` — Handle permission, capability and provider failure; distinguish an older Hermes server without native voice-live from missing credentials, rejected API keys (`api_key_rejected`), server authentication and provider access failures. Rejected provider updates remain visible without ending a connected call; closure messages describe the received reason without assuming account limits.
- `voice.live-settings` — Configure profile-owned GPT-Live account/billing mode (`voice.gpt_live.auth`), voice (including ChatGPT subscription voices, OpenAI Live API / `gpt-live-1.2` regional voices, and custom voice IDs; switching auth lanes auto-resets an incompatible voice to that lane's default), model, instructions and greeting in **Administration → Profile → Voice → Live voice (GPT-Live)**, reachable from **App settings → Voice**.

## How to get to it (user POV)

Configure GPT-Live account mode and voice in **Administration → Profile → Voice → Live voice (GPT-Live)** (also linked from **App settings → Voice**), then tap the waveform icon beside the microphone in a connected chat’s message field. Live calls use Hermes's native `/api/audio/voice-live/*` routes with the profile's configured ChatGPT sign-in, OpenAI API key, or paid Nous account — no plugin is required. The app-wide floating call card and persistent Android notification expose call controls.

For dictation/read-aloud, in App settings choose device or Hermes input/output. Tap the chat or group microphone to dictate into an editable draft, and use a reply playback action to hear it. Stop or cancel explicitly.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  The controller tests cover stock `/api/audio/voice-live/{status,session,release}` negotiation for both `frameless_bidi` (ChatGPT subscription) and `live` (`session.*` OpenAI API / Nous credits), `api_key_rejected` mapping, profile binding, safe errors and retirement during negotiation. Profile voice checks open **Live voice (GPT-Live)** in **Administration → Profile → Voice** and render `voice.gpt_live.*` controls (including regional `gpt-live-1.2` API voices and incompatible-voice auto-reset on auth switch). Startup checks build stripped/budgeted developer context from cached/saved `system_prompt` or stock `SOUL.md` alongside structured recent turns.
  They also pass delegations through the call owner into the original chat once, reconstructing metadata-only API delegations from `session.input_transcript.delta` and resetting segments after assistant speech. The protocol suite verifies both `frameless_bidi` and `live` wire dialects, preflight capabilities, negotiated identity, H.264 SDP video-answer acceptance (`sdpAnswerAcceptsVideo`), narrow video-offer rejection classification, lossless bounded appends, idle thinking-note holding on API calls, `auth_fallback` notices, `release_id` cleanup and transcript replay deduplication.
  Session checks cover rejected commands, transport send failure, single-shot audio-only retry via `reopenOffer` without re-acquiring the microphone lease, and actual
  closure separately. Controller checks replay null-body native completions using the accumulated message stream, with completion before acknowledgment, hangup before completion,
  multiple completed tasks and exclusion of unrelated typed work. Queue edit checks retain the original voice delegation for undispatched edits and native replacements, including completion before replacement acknowledgment, while prepared dispatches keep fresh identities. Command checks cover explicit stop and status requests. Outbox tests
  verify recent spoken context survives reload. Startup history cannot submit
  work before fresh user speech is received. Native context tests cover cached
  prompt precedence, saved snapshots, fresh-profile inspection and cancellation
  while context is loading. Transcript tests cover replay, partial final events,
  identical distinct turns, profile isolation, hangup/disconnect retention and
  passive timeline projection. The UI suite checks both speakers, Copy, and
  departure/reopening and collapsed/expanded Hermes task details in both themes at normal and enlarged text. CI-mode checks also keep the composer reachable above the keyboard and scroll long voice errors while Dismiss stays reachable; real-font captures verify the same layouts. It also drives chat switching, the compact caption row, held return navigation and failed-return recovery while the call stays connected.

  ```sh
  flutter test --no-pub test/voice_processing_test.dart test/voice_workspace_test.dart
  flutter test --no-pub test/live_voice_session_test.dart test/live_voice_protocol_test.dart test/voice_preferences_test.dart test/voice_preferences_session_test.dart test/composer_draft_store_test.dart
  flutter test --no-pub test/live_voice_workspace_test.dart
  flutter test --no-pub --dart-define=LIVE_VOICE_REVIEW=true test/live_voice_workspace_test.dart
  flutter test --no-pub test/profile_workspace_controller_test.dart --plain-name "live voice"
  flutter test --no-pub test/profile_composer_queue_test.dart
  flutter test --no-pub test/profile_voice_test.dart test/hermes_voice_test.dart test/profile_voice_page_test.dart test/voice_arbitration_owner_test.dart
  ```

- **Android `voice`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py voice --output build/feature-verification/voice
  ```

## Gotchas

Offline recognition availability is an OS capability, not just a permission. Native offline samples do not prove live provider speech or human intelligibility. No additional charged provider calls are implied by this recipe.

The Android voice family includes a local WebRTC peer: it checks real audio
packets during Home/lock, foreground-service retention without notification
monitoring, and mute/end through the Android notification. It makes no provider
calls. Host UI renders use `--dart-define=LIVE_VOICE_REVIEW=true` with
`test/live_voice_workspace_test.dart`; captures are in
`build/feature-verification/live-voice/`.
Before that render suite, copy the Flutter SDK's material fonts
`Roboto-Regular.ttf` and `MaterialIcons-Regular.otf` to
`build/studio-roboto.ttf` and `build/studio-icons.otf`. Real fonts are required for visual captures; keyboard and large-text geometry
checks run in both CI-font and real-font modes.

Real subscription entitlement, API credits, provider delegation, audible
barge-in/echo and physical headset routing still require an operator-authorized
provider/device run. Source and offline tests cannot establish those properties.

For a deployed-provider check, use the exact connection and profile of the chat
that starts voice. A successful `/api/audio/voice-live/status`
request or call in `default` does not establish readiness in a named profile.
Keep the same `profile` query on readiness, session negotiation and release.
Stock Hermes `/api/audio/voice-live/status` reports `engines["gpt-live"]`
availability and configured `auth` mode (`auto`, `subscription`, `api_key`, `nous`).
The app submits the SDP offer and bounded structured `history` to
`/api/audio/voice-live/session` (and calls `/api/audio/voice-live/release` on hang-up
when Hermes returns a `release_id`).

Voice startup loads Hermes’s cached or saved system prompt (falling back to stock
`SOUL.md` on a brand-new chat), strips backend-only tool-use, skill-catalog,
coding-agent and desktop/Wing UI blocks client-side (retaining identity, memory
and runtime context), appends a voice handoff instruction, and bounds combined
startup `history` items below 7,000 approx tokens so ChatGPT’s realtime backend
does not silently drop startup context on HTTP 201 and OpenAI’s Live API receives
the same developer + conversation items.
Recent chat is passed as structured `user`/`assistant` turns: Wing selects up to 12 recent
non-empty visible turns (skipping empty tool-call rows and hidden synthetic
messages, replacing embedded images with `[image]` instead of raw base64, and
bounding each turn and total history to 8,000 characters). Deeper retrieval and all tool
work remain delegated to Hermes. Passive recording of all spoken turns still
awaits native Hermes integration. The local spoken transcript does not update shared chat history or memory and
is lost if Wing restarts. Hermes task requests and results remain separate saved
entries. In the current chat reading, replies to voice-submitted work appear under
“Hermes task details” using native submission/admission and saved-row identities;
similar wording is not treated as identity. Typed work that voice merely steers
keeps its ordinary display. Task provenance is local to the chat reading. Ordinary delegated work still uses Hermes's chat processing.
