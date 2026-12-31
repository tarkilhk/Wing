<p align="center">
  <a href="https://tarkilhk.github.io/Wing/">
    <img src="docs/images/wing-readme-hero-tagline.png" alt="Wing. Your agent, with you" width="1000">
  </a>
</p>

# Wing for Android

Wing is a free, open-source Android app for [Hermes Agent](https://github.com/NousResearch/hermes-agent). Start a task on your phone, put it away, and let Hermes work on your server. When you come back, you can see what it tried, answer a question, or send the finished report.

[**Download the signed APK**](https://github.com/tarkilhk/Wing/releases/latest) · [Explore Wing 2.1](https://tarkilhk.github.io/Wing/wing-2.html) · [Read the changelog](CHANGELOG.md) · [All 95 commits since 2.0.0](https://github.com/tarkilhk/Wing/compare/v2.0.0...v2.1.0)

## Try it in one conversation

1. Install Wing on **Android 10 or newer**. Choose the **arm64-v8a** APK for most phones.
2. Tap **Connect your agent**. Sign in to Hermes Cloud or enter your [self-hosted Hermes gateway Webapp address](docs/SELF_HOSTING.md). Check the connection, name it, and choose a profile with a model provider.
3. Ask “Plan five weeknight dinners and make a shopping list.” While Hermes works, type “Keep each meal under 20 minutes,” hold Send, and choose **Steer**.

[Connection help](docs/GETTING_STARTED.md) · [Follow and steer a task](https://tarkilhk.github.io/Wing/live-work.html) · [Talk to Hermes](https://tarkilhk.github.io/Wing/voice.html)

## Plan a trip with interactive cards

With **Wing Companion**, Hermes can build an interactive **A2UI** card inside a private chat. Pick your dates and budget, compare hotels, or edit an invitation. Submit your choices to the same conversation and find them there when you return.

<p align="center">
  <a href="https://tarkilhk.github.io/Wing/#a2ui-examples"><img src="website/assets/screenshots/a2ui-trip-dark.png" width="31%" alt="A2UI Kyoto trip planner with tabs, date pickers, budget slider, and chips"></a>
  <a href="https://tarkilhk.github.io/Wing/#a2ui-examples"><img src="website/assets/screenshots/a2ui-compare-dark.png" width="31%" alt="A2UI nested hotel comparison cards with star ratings, prices, details modals, and booking buttons"></a>
  <a href="https://tarkilhk.github.io/Wing/#a2ui-examples"><img src="website/assets/screenshots/a2ui-event-dark.png" width="31%" alt="A2UI surprise dinner organizer with date-and-time picker, searchable guest checklist, and multi-line invite editor"></a>
</p>

[Wing Companion](https://github.com/tarkilhk/wing-hermes-plugin) is a free plugin you install on Hermes from **Hermes administration → Agent plugins**. Alongside **interactive cards**, it adds **email drafts** you review and send in your Android mail app, **seven days of quota history** for supported providers, and **async A2A remote agents** you manage in **Bots → Remote**. [Set it up for your profiles](docs/WING_PLUGIN.md).

## Delegate to remote A2A agents

With **Wing Companion**, connect external A2A v1.0 (or v0.3) agents from **Bots → Remote**, test each Agent Card and `GetTask` capability probe, and choose which profiles can reach them. Works out of the box via bounded polling (with **Message sent** cards and manual **Check now**), or upgrades to instant push callbacks when a Callback base URL is set on `default`. Mention an allowed agent with `@` in chat and receive reports right back in your conversation with icon-only **Copy** and **Follow-up** controls.

<p align="center">
  <a href="https://tarkilhk.github.io/Wing/bots.html#remote"><img src="website/assets/screenshots/remote-agents-dark.png" width="30%" alt="Bots Remote tab with Receiver ready and configured external A2A agents"></a>
  <a href="https://tarkilhk.github.io/Wing/bots.html#remote"><img src="website/assets/screenshots/remote-agent-detail-dark.png" width="30%" alt="Remote agent detail screen with Agent Card skills, inline editing, and profile access toggles"></a>
  <a href="https://tarkilhk.github.io/Wing/bots.html#remote"><img src="website/assets/screenshots/remote-report-dark.png" width="30%" alt="In-chat signed Remote Agent report bubble with Needs input status, Copy, and Follow-up controls"></a>
</p>

## Wake up to a report you can question

Schedule a weekday briefing in **Routines** and send it to **Hermes Inbox**. Open the result in **Recents** and ask “What changed since yesterday?” The original report is already in the conversation. Forgot who made the file? Search **Library** across recent chats and jump back to its source.

<p align="center">
  <a href="https://tarkilhk.github.io/Wing/scheduled-tasks.html"><img src="website/assets/screenshots/routines-dark.png" width="30%" alt="Cross-profile Routines schedule list"></a>
  <a href="https://tarkilhk.github.io/Wing/recents.html"><img src="website/assets/screenshots/inbox-dark.png" width="30%" alt="Hermes Inbox deliveries in Recents"></a>
  <a href="https://tarkilhk.github.io/Wing/files.html"><img src="website/assets/screenshots/library-dark.png" width="30%" alt="Library search across profiles and recent chats"></a>
</p>

## Work across conversations

- **Switch chats with two fingers.** Swipe sideways to move between recent conversations. Pinch inward to browse a [stack of chat previews](https://tarkilhk.github.io/Wing/recents.html#switch).
- **Check the work behind an answer.** Follow live reasoning and tools chronologically in the Focus Stage, or open Activity to read tool output and subagent conversations. Select any snippet to insert an inline **Cite** chip at your cursor, quote-reply, jump a queued follow-up ahead, or review commands in the redesigned approval card with an **Inspect command** sheet and async script audit.
- **Talk and show Hermes what you see.** Start [GPT Live](docs/VOICE.md) in a chat or Bot Chat with regional GPT-Live 1.2 voices, live call stats, and mutually exclusive **live camera** or **Android screen sharing** on supported `gpt-live-1.2` calls (keep audio going with the screen locked, or share your screen across apps). Calls use your profile’s ChatGPT subscription, OpenAI API key, or paid Nous credits. No plugin is required.
- **Get a second opinion or delegate remotely.** Ask one bot to plan and another to check its assumptions in [hosted discussions with 2–6 bots](https://tarkilhk.github.io/Wing/bots.html) (cross-server groups need RoomLink and support text only). With Wing Companion, delegate long-running tasks to external [async A2A remote agents](https://tarkilhk.github.io/Wing/bots.html#remote) and receive signed reports right in your chat.
- **Take over a bot’s desktop.** With [Hermes Bot Screen](https://tarkilhk.github.io/Wing/bots.html#screen) configured, finish a step yourself and hand back control with a note.

<p align="center">
  <a href="https://tarkilhk.github.io/Wing/live-work.html#activity"><img src="website/assets/screenshots/focus-stage-dark.png" width="30%" alt="Chronological live Focus Stage with completed phase rail and active Focus Card"></a>
  <a href="https://tarkilhk.github.io/Wing/live-work.html#review"><img src="website/assets/screenshots/approval-audit-dark.png" width="30%" alt="Live command approval card with async Script Audit, Eye inspect button, and anchored actions"></a>
  <a href="https://tarkilhk.github.io/Wing/results.html#messages"><img src="website/assets/screenshots/cite-chips-dark.png" width="30%" alt="Inline Cite chips inside the composer and quote card in chat"></a>
</p>

## Know which account or server needs attention

Tap the quota indicator above your message to check the account you’re using and when its limits reset. In the redesigned **Connections** hub, browse 139 official brand icons, paste an API key with automatic provider detection and live verification, and choose which apps and MCP tools each profile can use. Update **Agent plugins** across several profiles at once. Open [Fleet](https://tarkilhk.github.io/Wing/health.html) to see which server needs an update or is running low on disk.

<p align="center">
  <a href="https://tarkilhk.github.io/Wing/usage.html"><img src="website/assets/screenshots/account-dark.png" width="30%" alt="Account usage with live quotas, burn pace, credits, and 7-day trends"></a>
  <a href="https://tarkilhk.github.io/Wing/administration.html#connections"><img src="website/assets/screenshots/connections-dark.png" width="30%" alt="Unified Connections with OAuth providers, MCP connectors, and messaging"></a>
  <a href="https://tarkilhk.github.io/Wing/administration.html#wing-plugin"><img src="website/assets/screenshots/plugins-dark.png" width="30%" alt="Agent plugins manager with Wing Companion and update badges"></a>
</p>

## Give a task more room

Wing adapts to the window on foldables, tablets, Chromebooks, and Android desktops. Open a run beside its schedule, or preview a file without leaving the search results. With a keyboard, press **Ctrl+Enter** to send.

[![Three-pane Routines workspace showing schedules, task details, and selected run](website/assets/screenshots/routines-wide.png)](https://tarkilhk.github.io/Wing/wing-2.html#desktop)

## Help and contribute

For recurring issues, export a diagnostic ZIP from **App settings → About → Diagnostic logs**. Check the [privacy details](PRIVACY.md#local-diagnostic-logs) before sharing it.

[User guides](docs/README.md) · [Known limitations](docs/KNOWN_LIMITATIONS.md) · [Issues](https://github.com/tarkilhk/Wing/issues) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Privacy](PRIVACY.md) · [MIT license](LICENSE) · [Notices](NOTICE.md) · [Sponsor on GitHub](https://github.com/sponsors/tarkilhk) · [Ko-fi](https://ko-fi.com/tarkil)
