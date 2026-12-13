# Set up the Wing plugin for Hermes

The Wing plugin for Hermes adds live voice conversations, interactive answers and email draft cards
to Wing through your Hermes server. It is a separate, optional server plugin.
Installing or updating the Android app does not install it on Hermes. Ordinary
text chats, dictation and read-aloud work without it.

The plugin runs on current upstream Hermes, with its dashboard and gateway
reachable from Wing. Use Wing plugin 0.4.0 or newer
with the matching Android app. [Wing plugin releases](https://github.com/tarkilhk/wing-hermes-plugin/releases)
The plugin's version is separate from Wing's Android version.

## Install from your phone

1. Connect to the Hermes server you want to change. Open **App settings → Hermes
   → Wing plugin** to enter the unified plugin manager.
2. Profiles where Wing is active appear under **Enabled**; disabled and uninstalled profiles appear under **Not enabled**.
3. Use the top update action to update all **enabled** profiles that are behind the latest release (disabled and uninstalled profiles are skipped). To install Wing in a new profile or enable a disabled copy, use the action beside that profile under **Not enabled**. Review any capability/hook widening, pinned-commit replacement, or security-scan confirmation before continuing.
4. Tap any profile row to inspect its commit, activation result, and **Chat cards** settings (`wing_answers` switch and `conversation.cards` permission). If the gateway needs a restart, Wing opens a confirmation warning that active work will be interrupted. Confirm to restart directly from Wing, or use the restart icon beside **Gateway restart required** (or the header overflow menu) later. A dashboard or Desktop dependency restart is reported separately. When tools or instructions are deferred, open a new chat to use them. Live activation does not require a gateway restart.

Install and enable the plugin in every profile where you want these features.
Enabling it in `default` alone does not enable it in your other profiles.
Opening the manager never installs or updates anything automatically.

For command-line setup, the plugin's [installation instructions](https://github.com/tarkilhk/wing-hermes-plugin#install)
include both default and named profiles. Its [source repository](https://github.com/tarkilhk/wing-hermes-plugin)
also documents requirements and credits.

## Start a live conversation

Live conversations use the ChatGPT subscription in the chat's Hermes profile.
Enable the Wing plugin there and sign in to OpenAI Codex with voice access.
Voice requires a Wing plugin release that supports the v3 voice routes.

Open a connected ordinary chat or Bot Chat and tap **Start voice conversation**, the waveform beside
the dictation microphone inside the message field. Allow microphone and
notification access; allow Bluetooth access if using a headset. The floating call
card shows the original chat title, duration, mute, audio routing and End voice.
Entering another conversation reveals captions and **Return to voice chat**;
returning hides those controls and resets captions off without ending the call.
Group discussions cannot start live calls.

Choose **GPT-Live voice** in **App settings → Voice**. The choice applies to
your next call and leaves the server profile settings intact. The speaker beside
the picker plays a bundled sample offline.

The voice service can delegate tasks to your Hermes agent. Handle approvals
and questions in the originating chat. Ending voice does not stop accepted
Hermes work; say “stop the task” or use the chat's Stop control to cancel it.

Audio goes directly to OpenAI, together with relevant context and task results.
Provider credentials stay on Hermes. Local speech entries marked **Not saved
to Hermes** disappear when Wing restarts; complete spoken exchanges are not yet
saved to shared history or memory because Hermes lacks the supported recording
operation Wing needs for external voice turns. Installing the plugin does not
remove this limitation. Hermes saves its delegated task results normally.
See the [upstream proposals and their status](VOICE.md#why-the-full-spoken-conversation-is-not-saved). See the [voice guide](VOICE.md) for details and controls.

## Make a choice or fill a form in chat

Open **App settings → Hermes → Wing plugin → Profiles**. Install or enable Wing plugin 0.5.0 or later beside the profile you use for chat (0.6.0 with Wing 1.6.0+ unlocks the full 18-component A2UI v1.0 catalog including text/number inputs, checkboxes, sliders, date/time pickers, tabs, cards, modals, and action buttons). The manager shows the number of profiles with cards permission. Use its chat icon to ask **default** to set up profiles missing permission. The prepared request names those profiles. Review it and tap **Send**. Reopen the manager to check the results.

For a single profile, open **Profiles**. Under **Interactive cards**, tap the power icon if the answers toolset is off. If permission is missing, tap the chat icon. Wing opens a new chat in that profile with a request to grant `conversation.cards`. Review it and tap **Send**. Hermes uses its local interactive terminal to run the enable command and check the grant. This requires terminal and process tools on the Hermes host. Return to Profiles to see the saved permission.

In a new private chat, try
“Let me choose a report cadence and the sections to include.” Select your
preferences and tap the card’s send icon to continue the conversation.
Asking for a fact or for Hermes’s recommendation normally produces a text reply.

## Draft an email

Grant Wing **conversation.cards** when Hermes prompts for consent, enable the
profile's **wing_email** toolset, and start a new private chat. To review grants
for an existing installation, run `hermes plugins enable wing` interactively
in that profile.
For example, ask: “Draft an email to Alex at alex@example.com asking to move
our meeting to Thursday afternoon.” When Hermes uses the draft tool, the
in-process gateway posts its card after the turn.

Review the card's recipients, subject and body. Tap the envelope-arrow action
and choose an Android email app. The draft opens there with its fields filled
in, including any CC or BCC recipients. Edit and send in that app. Wing and the
plugin do not send the email or need access to your email account.

Ask Hermes to revise the draft to get a new version. Old cards keep the text
and recipients they originally showed. Drafts stay in the selected Hermes
profile. Email cards need neither an OpenAI account nor a voice subscription.
If card posting fails, Hermes can still read the saved draft version. The
isolated Hermes plugin host cannot post native cards.

## Update and recover

Use **Refresh** to read installed state and check the latest GitHub release.
The manager explains network errors, timeouts, rate limits and invalid release
responses. A failed GitHub check keeps installed information visible and blocks
updates that cannot be verified; resolve the error and refresh before retrying.
A profile with an unknown state needs its own refresh before an action is offered.

New installations are pinned to the exact published release commit. Replacing
an existing pinned copy asks you to confirm the target and affected profiles.
An unpinned copy follows its configured branch or catalog, which may not yet
match GitHub's latest release. A current profile has no update action.

If Hermes requires a forced reinstall, read its confirmation: caution-level
scan warnings may be accepted, while dangerous findings remain blocked. A
refusal retains the server's explanation. After an uncertain write or readback,
refresh before repeating the action. Do not assume an unavailable version means
the plugin is missing.

You can return to App settings and reopen the manager to follow its progress.
Leaving settings or switching servers stops changes that have not been sent;
a command already sent to Hermes may still complete. Check each profile's
result, including any restart instruction. One failed profile does not block
maintenance of another whose state has been verified.

[All guides](README.md) · [Voice](VOICE.md) · [Privacy](../PRIVACY.md)
