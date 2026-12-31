# Set up Wing Companion for Hermes

Wing Companion (`wing`) adds interactive forms,
email draft cards, seven-day provider quota history, Wing chat origin tags and
opt-in asynchronous A2A remote agents
through your Hermes server. It is a separate, optional server plugin.
Installing or updating the Android app does not install it on Hermes. Ordinary
text chats, live GPT-Live voice conversations, dictation and read-aloud work without it.

The plugin runs on current upstream Hermes, with its gateway Webapp reachable
from Wing. See [Wing Companion releases](https://github.com/tarkilhk/wing-hermes-plugin/releases)
for server versions. The plugin's version is separate from Wing's Android version.

## Install from your phone

1. Connect to the Hermes server you want to change. Open **Hermes administration
   → Agent plugins** (also reachable from **Bot settings → Agent plugins**, or
   via **App settings → Hermes → Wing Companion**).
2. Open **Wing companion plugin**. Find it under **Market** for a new
   installation, or under **Installed** (**Custom** filter) if it is already
   installed in the selected profile.
3. Choose the update channel for Hermes to track:
   - **Official Hermes catalog** — curated catalog pin
     (`plugin-catalog/wing.yaml`), updated when Hermes bumps the catalog.
   - **GitHub main (tarkilhk)** — unpinned `tarkilhk/wing-hermes-plugin`,
     tracked natively by Hermes Update and Auto-update.
4. To install, sync or remove Wing Companion across one or several profiles, tap
   the **Install / update** (or **Remove**) icon in the detail toolbar with the
   current profile preselected, or hold the same icon to preselect all eligible
   profiles. This opens **Deploy Wing** with **Install / sync** and **Remove**
   modes and quick-select chips.
5. Review any requested capabilities, hook changes or security-scan findings
   before continuing. Caution-level scan findings require explicit confirmation;
   dangerous findings remain blocked.
6. You can leave **Deploy Wing** while a batch runs and tap the hovering status
   card to return to live progress, pending reviews and per-profile results. If
   Hermes reports that a gateway restart is required, Wing opens a confirmation
   warning that active work will be interrupted. When tools or instructions are
   deferred, open a new chat to use them. Live activation does not require a
   gateway restart.

Install and enable Wing Companion in every profile where you want these
features. Enabling it in `default` alone does not enable it in your other
profiles. Opening **Agent plugins** never installs or updates anything
automatically.

For command-line setup, the plugin's [installation instructions](https://github.com/tarkilhk/wing-hermes-plugin#install)
include both default and named profiles. Its [source repository](https://github.com/tarkilhk/wing-hermes-plugin)
also documents requirements and credits.

## Make a choice or fill a form in chat

Open **Hermes administration → Agent plugins**, select the profile you use for
chat (or switch profiles in the detail page header), and open **Wing
Companion**.

Under **Chat cards**:

1. Check **Allow posting cards** (`conversation.cards`). If permission is
   missing, tap the chat icon beside it. Wing prepares a request in a new chat
   for that profile to grant `conversation.cards`. Review it and tap **Send**.
   Hermes uses its local interactive terminal to run the enable command and
   check the grant (this requires terminal and process tools on the Hermes
   host). Return to the detail page to confirm **Allowed**.
   - After a multi-profile deployment in **Deploy Wing** where two or more
     profiles need card approval, tap the chat icon beside the profile filters
     to open a single prepared request in `default` for all missing profiles, or
     use an individual profile's chat icon.
2. Enable **Interactive UI toolset** (`wing_a2ui`). Wing Companion 0.6.0+
   supports the full 18-component A2UI v1.0 catalog (text and number inputs,
   checkboxes, sliders, date/time pickers, tabs, cards, modals and action
   buttons).

In a new private chat, try “Let me choose a report cadence and the sections to
include.” Select your preferences and tap the card's send icon to continue the
conversation. Asking for a fact or for Hermes's recommendation normally produces
a text reply.

## Draft an email

Grant Wing Companion `conversation.cards` under **Chat cards**, enable **Email
drafts toolset** (`wing_email`), and start a new private chat on the in-process
Hermes gateway. To review grants from the command line, run
`hermes plugins enable wing` interactively in that profile.

For example, ask: “Draft an email to Alex at alex@example.com asking to move our
meeting to Thursday afternoon.” When Hermes uses the draft tool, the in-process
gateway posts a native Hermes card after the turn.

Review the card's recipients, subject and body. Tap the envelope-arrow action
and choose an Android email app. The draft opens there with its fields filled
in, including any CC or BCC recipients. Edit and send in that app. Wing and the
plugin do not send the email or need access to your email account.

Ask Hermes to revise the draft to get a new version. Old cards keep the text and
recipients they originally showed. Drafts stay in the selected Hermes profile.
Email cards need neither an OpenAI account nor a voice subscription. If card
posting fails, Hermes can still read the saved draft version. The isolated
Hermes plugin host cannot post native cards.

## Track seven-day quota history

When Wing Companion is active and exposes its quota history endpoint, Wing
renders seven-day allowance trends alongside live provider limits under
**Usage → Providers** and **Chat actions → Account usage**. Charts populate as
samples arrive.

## Connect remote A2A agents

On Hermes 1.1.2+, Wing Companion (`0.7.2+` / `0.8.0+`) includes an opt-in
**Remote agents** module (`wing_a2a` toolset and `async` skill) unified with
Hermes's native `a2a_agents` config for delegating long-running tasks to
external standard A2A v1.0 (or v0.3) agents:

1. Add remote agents from **Bots → Remote** on Android (or **Settings → Plugins
   → Wing Companion** in Hermes Desktop). Pre-save **Test connection** verifies
   the peer's Agent Card and `GetTask` support at zero LLM cost and shows the
   delivery mode (**Instant push**, **Auto-check (polling)**, or **Sync only**).
   Optional bearer tokens are saved write-only in `default`'s `.env`
   (unauthenticated/loopback peers need no token), and agents can be renamed
   atomically inline.
2. **Works out of the box with polling — optional instant push:** Delegations
   complete automatically via bounded `GetTask` auto-check polling (with
   in-chat **Message sent** cards, manual **Check now**, and **Cancel**). To
   enable **Instant push** callbacks for push-capable peers, open **Hermes
   administration → Agent plugins → Wing Companion** on `default` and enter the
   optional host **Callback base URL** (routing `/a2a/notifications` to port
   `8644` on `default`).
3. Any allowed profile with Wing Companion and `wing_a2a` enabled can call
   `delegate_async`; completed reports route back through the `default` host
   broker strictly to the originating profile and chat.

## Update and recover

Pull down to refresh in **Agent plugins** or on the **Wing Companion** detail
page to reload installed versions, tracking channel, commit SHA and reported
updates.

You can switch between **Official Hermes catalog** and **GitHub main
(tarkilhk)** on the detail page or in **Deploy Wing**. Switching from a pinned
or catalog copy to unpinned GitHub main removes the pinned install metadata
before reinstalling from `tarkilhk/wing-hermes-plugin`, verifies the new channel
and version, restores enabled `wing_a2ui` and `wing_email` toolsets, and notes
if `conversation.cards` needs re-approval under **Chat cards**.

If Hermes flags a security scan or widened capabilities, read the review dialog:
caution-level scan findings may be accepted explicitly, while dangerous findings
remain blocked. A refusal retains Hermes's explanation, and when Hermes names a
terminal `hermes plugins ...` command, Wing offers an approval dialog to open a
prepared chat in that profile. After an uncertain write or readback, refresh
before repeating the action. Do not assume an unavailable version means the
plugin is missing.

Active deployments continue if you navigate away from **Deploy Wing**; tap the
hovering status card to return. Check each profile's result, including any
restart notice. One failed profile does not block maintenance of another whose
state has been verified.

[All guides](README.md) · [Voice](VOICE.md) · [Privacy](../PRIVACY.md)
