<p align="center">
  <a href="https://tarkilhk.github.io/Wing/">
    <img src="docs/images/wing-readme-hero-tagline.png" alt="Wing. Your agent, with you" width="1000">
  </a>
</p>

# Wing for Android

Wing is a free, open-source Android app for [Hermes Agent](https://github.com/NousResearch/hermes-agent). Start a task on your phone, put it away, and let Hermes work on your server. When you come back, you can see what it tried, answer a question, or send the finished report.

[**Download the signed APK**](https://github.com/tarkilhk/Wing/releases/latest) · [Explore Wing 2.1](https://tarkilhk.github.io/Wing/wing-2-1.html) · [Read the changelog](CHANGELOG.md) · [All 145 commits since 2.0.0](https://github.com/tarkilhk/Wing/compare/v2.0.0...v2.1.0)

## Try it in one conversation

1. Install Wing on **Android 10 or newer**. Choose the **arm64-v8a** APK for most phones.
2. Tap **Connect your agent**. Sign in to Hermes Cloud or enter your [self-hosted Hermes gateway Webapp address](docs/SELF_HOSTING.md). Check the connection, name it, and choose a profile with a model provider.
3. Ask "Plan five weeknight dinners and make a shopping list." While Hermes works, type "Keep each meal under 20 minutes," hold Send, and choose **Steer**.

[Connection help](docs/GETTING_STARTED.md) · [Follow and steer a task](https://tarkilhk.github.io/Wing/live-work.html) · [Talk to Hermes](https://tarkilhk.github.io/Wing/voice.html)

## Plan a trip with interactive cards

With **Wing Companion**, Hermes can build an interactive **A2UI** card inside a private chat. Pick your dates and budget, compare hotels, or edit an invitation. Submit your choices to the same conversation and find them there when you return.

<p align="center">
  <a href="https://tarkilhk.github.io/Wing/#a2ui-examples"><img src="website/assets/screenshots/a2ui-trip-dark.png" width="31%" alt="A2UI Kyoto trip planner with tabs, date pickers, budget slider, and chips"></a>
  <a href="https://tarkilhk.github.io/Wing/#a2ui-examples"><img src="website/assets/screenshots/a2ui-compare-dark.png" width="31%" alt="A2UI nested hotel comparison cards with star ratings, prices, details modals, and booking buttons"></a>
  <a href="https://tarkilhk.github.io/Wing/#a2ui-examples"><img src="website/assets/screenshots/a2ui-event-dark.png" width="31%" alt="A2UI surprise dinner organizer with date-and-time picker, searchable guest checklist, and multi-line invite editor"></a>
</p>

[Wing Companion](https://github.com/tarkilhk/wing-hermes-plugin) is a free plugin you install on Hermes from **Hermes administration → Agent plugins**. Alongside **interactive cards**, it adds **email drafts** you review and send in your Android mail app, **seven days of quota history** for supported providers, **async A2A remote agents** in **Agents** (`Remote` filter), and **custom connection icons** synced across your devices. [Set it up for your profiles](docs/WING_PLUGIN.md).

## Install curated agents and delegate remotely

Open **Agents** (`All · Local · Remote`) to manage your local Hermes agents alongside external A2A peers, with **Groups** promoted to its own menu entry and a customizable **Navigation menu** in **App settings**. Tap the storefront icon (or expand `+` → **Marketplace**) to browse Hermes 1.1.3+'s curated **Agents Marketplace**: every install creates a separate non-default profile with paused-by-default routines, post-install key/connector/plugin setup, starter prompts, and reviewed updates.

With **Wing Companion**, add external A2A v1.0 or v0.3 agents from `+` → **Remote agent**, test the connection before saving, and choose which profiles can reach them. Polling works right away without setting up a webhook, or you can add a callback URL on `default` for instant push. Mention an agent with `@` in chat and get reports back in the same conversation with Copy and Follow-up controls.

<p align="center">
  <a href="https://tarkilhk.github.io/Wing/bots.html#marketplace"><img src="website/assets/screenshots/agent-marketplace-dark.png" width="30%" alt="Curated Agents Marketplace with Official and Community filters, installed badges, and updates"></a>
  <a href="https://tarkilhk.github.io/Wing/bots.html#remote"><img src="website/assets/screenshots/remote-agents-dark.png" width="30%" alt="Agents screen filtered to Remote with Push and polling ready and configured external A2A agents"></a>
  <a href="https://tarkilhk.github.io/Wing/bots.html#remote"><img src="website/assets/screenshots/remote-report-dark.png" width="30%" alt="In-chat signed Remote Agent report bubble with Needs input status, Copy, and Follow-up controls"></a>
</p>

## Wake up to a report you can question

Schedule a weekday briefing in **Routines** and send it to **Hermes Inbox**. Open the result in **Recents** and ask "What changed since yesterday?" The original report is already in the conversation. Forgot who made the file? Search **Library** across recent chats and jump back to its source.

<p align="center">
  <a href="https://tarkilhk.github.io/Wing/scheduled-tasks.html"><img src="website/assets/screenshots/routines-dark.png" width="30%" alt="Cross-profile Routines schedule list"></a>
  <a href="https://tarkilhk.github.io/Wing/recents.html"><img src="website/assets/screenshots/inbox-dark.png" width="30%" alt="Hermes Inbox deliveries in Recents"></a>
  <a href="https://tarkilhk.github.io/Wing/files.html"><img src="website/assets/screenshots/library-dark.png" width="30%" alt="Library search across profiles and recent chats"></a>
</p>

## Work across conversations

- **Switch chats with two fingers.** Swipe sideways to move between recent chats, agent chats, and hosted groups with steady edge-ripple slots. Pinch inward to browse a [stack of chat previews](https://tarkilhk.github.io/Wing/recents.html#switch).
- **Check the work behind an answer.** Watch live reasoning and tool calls unfold step by step, or open Activity afterward to read tool output and subagent chats. Scrub reasoning depth on the composer's curved thinking dial beside the model brand icon, highlight any snippet to drop a Cite chip into your draft, quote-reply, bump a queued message ahead, or tap a command approval card to read the full script and its background audit.
- **Talk and show Hermes what you see.** Start a [GPT Live](docs/VOICE.md) call in any chat or agent chat with GPT-Live 1.2 regional voices, live call stats, and camera or Android screen sharing on supported calls. Keep talking with the screen locked, or share your screen across apps. Calls use your profile's ChatGPT subscription, OpenAI API key, or paid Nous credits, with no plugin needed.
- **Get a second opinion or delegate remotely.** Ask one agent to plan and another to poke holes in it in [hosted Groups with 2 to 6 agents](https://tarkilhk.github.io/Wing/bots.html#discussion) (cross-server groups need RoomLink and accept text only). Install curated agents from [Agents Marketplace](https://tarkilhk.github.io/Wing/bots.html#marketplace), or hand off longer jobs to external [A2A remote agents](https://tarkilhk.github.io/Wing/bots.html#remote) with Wing Companion and get their reports back in the same chat.
- **Take over an agent's desktop.** With [Hermes Bot Screen](https://tarkilhk.github.io/Wing/bots.html#screen) configured, finish a step yourself and hand back control with a note.

<p align="center">
  <a href="https://tarkilhk.github.io/Wing/live-work.html#activity"><img src="website/assets/screenshots/focus-stage-dark.png" width="30%" alt="Step-by-step live Focus Stage with completed phase rail and active Focus Card"></a>
  <a href="https://tarkilhk.github.io/Wing/live-work.html#review"><img src="website/assets/screenshots/approval-audit-dark.png" width="30%" alt="Live command approval card with async Script Audit and anchored actions"></a>
  <a href="https://tarkilhk.github.io/Wing/results.html#messages"><img src="website/assets/screenshots/cite-chips-dark.png" width="30%" alt="Inline Cite chips inside the composer and quote card in chat"></a>
</p>

## Know which account or server needs attention

Tap the quota indicator above your message to check the account you're using and when its limits reset. In **Connections**, see what needs attention first, browse 642 built-in icons (or sync custom icons with Wing Companion), paste an API key to auto-detect the provider and test it live, and choose which apps and MCP tools each profile can use. Update **Agent plugins** across several profiles at once. Open [Fleet](https://tarkilhk.github.io/Wing/health.html) to see which server needs an update or is running low on disk.

<p align="center">
  <a href="https://tarkilhk.github.io/Wing/usage.html"><img src="website/assets/screenshots/account-dark.png" width="30%" alt="Account usage with live quotas, burn pace, credits, and 7-day trends"></a>
  <a href="https://tarkilhk.github.io/Wing/administration.html#connections"><img src="website/assets/screenshots/connections-dark.png" width="30%" alt="Unified Connections with OAuth providers, MCP connectors, and messaging"></a>
  <a href="https://tarkilhk.github.io/Wing/administration.html#wing-plugin"><img src="website/assets/screenshots/plugins-dark.png" width="30%" alt="Agent plugins manager with Wing Companion and update badges"></a>
</p>

## Give a task more room

Wing adapts to the window on foldables, tablets, Chromebooks, and Android desktops. Open a run beside its schedule, or preview a file without leaving the search results. With a keyboard, press **Ctrl+Enter** to send.

[![Three-pane Routines workspace showing schedules, task details, and selected run](website/assets/screenshots/routines-wide.png)](https://tarkilhk.github.io/Wing/workspaces.html#desktop)

## Help and contribute

For recurring issues, export a diagnostic ZIP from **App settings → About → Diagnostic logs**. Check the [privacy details](PRIVACY.md#local-diagnostic-logs) before sharing it.

[User guides](docs/README.md) · [Known limitations](docs/KNOWN_LIMITATIONS.md) · [Issues](https://github.com/tarkilhk/Wing/issues) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Privacy](PRIVACY.md) · [MIT license](LICENSE) · [Notices](NOTICE.md) · [Sponsor on GitHub](https://github.com/sponsors/tarkilhk) · [Ko-fi](https://ko-fi.com/tarkil)
