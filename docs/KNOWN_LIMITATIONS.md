# Good to know

Wing connects to the Hermes dashboard and Desktop Gateway. An API key alone is not enough.

- **Stay connected.** Wing keeps recent chats and drafts through outages and reconnects automatically, with retry delays capped at 30 seconds. The Wing feathers pulse in the header during recovery while known Recents cards remain available; these cards reflect the last received data until fresh reads finish. Opening a saved chat during recovery continues after the chat list closes; Back cancels that opening. Returning to Wing or using **Retry** attempts recovery immediately. Sign-in, access and configuration errors need attention before recovery can succeed. Dashboard reads, downloads, uploads and state writes time out and cancel their HTTP connection when the server stops responding; uncertain writes are never automatically replayed.
- **Check uncertain delivery.** Wing retains a message whose delivery is uncertain and pauses its queue, including after reopening the app. Check the chat's server history, then edit or remove the uncertain message before resuming. Wing does not automatically resend it.
- **Get alerts.** Wing can notify you while you use other apps. Allow background battery use for screen-off alerts, and reopen Wing after restarting your phone. Alerts require Wing to stay connected in the background; if Android terminates the app process, turns finished while the app is stopped do not arrive as push notifications.
- **Go offline.** You can read some recent chats without a connection; sending needs Hermes. A configuration backup saves connections and app settings. Conversations stay on your Hermes server.

- **Live voice history depends on Hermes.** Full GPT Live conversations are not
  yet saved to shared Hermes history or memory because the required supported
  recording operation is missing upstream. Spoken entries remain local until
  Wing restarts; delegated Hermes tasks and results are saved normally.
  [Explanation and upstream proposals](VOICE.md#why-the-full-spoken-conversation-is-not-saved).

[See what Wing can do](FEATURES.md)
