# Configure provider access

Inspect and edit credentials or complete device-code and PKCE browser sign-in for the intended profile; retry, cancel or leave without a stale attempt publishing credentials.

Feature ID: `administration-providers`.

## Sub-features

- `administration-providers.metadata` — Read the selected profile credential state.
- `administration-providers.credentials` — Save, reveal/hide draft input, run a read-only live key check (`POST /api/providers/validate`), or remove only an admitted key.
- `administration-providers.signin` — Complete, cancel, or retire provider authorization across device-code, PKCE, and CLI-backed (`cli_login`) sign-in flows; inspect `cli_missing` guidance and manage pooled multi-account logins (`GET`/`DELETE /api/providers/oauth/{provider}/accounts`); initialize and refresh `provider.auth.status` on profile connect and reconnect, and receive live `provider.auth.changed` stale-login alerts in Connections, Health alerts, and active chats with one-tap `provider.auth.refresh` hot-swap recovery.

## How to get to it (user POV)

Open **Connections** from Hermes administration or Bot settings for the intended profile, or jump directly to **Providers** from Health, Model defaults, or Administration search (**Providers & keys**). Tap any OAuth provider such as **Google AI Ultra plan** to open its account and sign-in actions directly, or tap any API-key provider (configured or unconfigured) to paste, verify, replace, or remove its key and manage per-provider **Backup keys** rotation inside the same editor.

Use the floating bottom-right **`+` / `Key+`** button on **Connections** to open the paste-first **Add API key / Add connection** sheet: paste from the clipboard to auto-detect common key prefixes (`sk-proj-`, `sk-or-`, `sk-ant-`, `AIza`, etc.; ambiguous `sk-` prompts for an explicit choice), choose **Add as backup key** or **Replace primary key** when a provider already has a key, or pick a popular provider directly.

Items that need attention (expired tokens, stale OAuth health, or incomplete API-key pool entries) appear first, followed by connected providers and available providers. Alias model-provider env vars are collapsed to one card per provider across Needs attention, Providers, Add an AI provider, and Search (preserving alias search terms). On non-`default` profiles, borrowed `env:*` pool stubs that appear empty only because `default`’s `.env` is not inherited — while the matching entry in `default` has a valid key preview — are ignored rather than flagged as incomplete. Inherited OAuth logins (`status.inherited` from `GET /api/providers/oauth`) and genuinely incomplete static API-key pool entries shared with `default` are visually distinguished with a 7/9 dashed card outline and origin label (**Inherited from default** / **Shared with default**), alongside a compact subheader **Hide inherited** / **\<profile\> only** toggle (which moves above Search at enlarged text) and a **Show** recovery banner when inherited rows are hidden. Self-owned incomplete static API-key entries (excluding OAuth and refresh-token rows) and shared-with-`default` entries offer an icon-only remove action that explicitly confirms the target profile (`default` or the active profile) and entry count, revalidates the live pool before each `DELETE /api/credentials/pool/{provider}/{index}`, and verifies readback; unverified (`unknown`) ownership withholds deletion.

Inspect credentials, manage a key, or start the supported device-code or PKCE browser sign-in/renewal flow (including Google AI Ultra and any PKCE-capable provider plugin). For PKCE providers, Wing binds a temporary phone loopback listener when the authorization URL uses a loopback callback, opens the system browser, relays the captured callback to Hermes, and keeps a manual callback URL paste fallback available.

**Sign in** and **Sign in again** start one attempt inline on the provider
detail screen immediately. PKCE opens the browser after Hermes returns the
authorization URL. Device-code providers show the code and an **Open sign-in
page** action inline. External-only providers expand server sign-in and removal
instructions inline on the same screen. The **Sign in** button indicates
startup; approval refreshes credential status in place. An expired attempt
offers **Start again**. An uncertain start reports its state without starting a
second attempt.

Google's number-matching prompt is completed in Google's sign-in browser tab.
Use Android **Recent apps** to find the number in that tab and switch back to
the Google prompt. Wing opens authorization in a browser tab and shows this
guidance while waiting. Hermes does not expose Google's verification number
to Wing.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/administration_navigation_test.dart --plain-name 'Connections opens Google AI Ultra'
  flutter test --no-pub test/provider_credential_lifetime_test.dart test/provider_recovery_screen_test.dart test/provider_device_sign_in_session_test.dart
  ```

- **Android `administration`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py administration --output build/feature-verification/administration-providers
  ```

## Gotchas

Stored metadata is not proof of provider quota or generation. Key removal does not revoke the upstream account. Actual OAuth or device sign-in needs that provider/account and explicit mutation approval.
