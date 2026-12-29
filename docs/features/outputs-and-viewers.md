# Find, open, save and share chat items

Discover generated files, open an image, document or other supported preview, then copy, save or share it; return safely after a failed or retired viewer read.

Feature ID: `outputs-and-viewers`.

## Sub-features

- `outputs-and-viewers.discover` — Find images, files and links belonging to the chat (via **Chat items**) or across recent chats on the connected instance (via the drawer's **Library** destination), including sent attachments and generated results. Explicit Markdown links, `MEDIA:` references, `::preview{file="..."}` directives, and producer receipts count. Literal code paths and code examples are excluded from implicit discovery. Cross-chat Library indexes cached messages immediately and scans up to 24 recent chats per refresh, reporting exact indexed-vs-known coverage honestly without implying older chats were scanned.
- `outputs-and-viewers.source` — Open the exact saved message that supplied an item. Repeated references use the newest loaded occurrence.
- `outputs-and-viewers.preview` — Open readable original content. Pinch images to enlarge them across the full viewer area, including the space around the fitted image; pan while zoomed. Single images and attachment galleries share this behavior.
- `outputs-and-viewers.history` — In the open chat, choose **Chat items** and the file’s History icon. Select a checkpoint to inspect its text, image or comparison with the current file. Confirm **Restore this file** for the displayed path and version. Changes to the disk copy require a fresh comparison. If delivery is uncertain, reload before deciding again. Restoring leaves other files and messages intact. Links and Library results do not grant restore access.
- `outputs-and-viewers.export` — Copy, save or share the intended result. File downloads have no fixed size cap in Wing.

## How to get to it (user POV)

Choose **Library** in the navigation drawer to browse images, files and links across recent chats on the connected server. Filter by type (**All**, **Images**, **Files**, **Links**), by agent profile, or search by filename, path, chat title or agent. Tap any item to open its action sheet with icon-only **Preview**, **Go to source message**, **Share** (for remote files), and **Copy** controls. Pull to refresh (or tap the wide-layout header refresh icon) to scan up to 24 recent chats with visible header Wing progress; partial chat read failures retain indexed items and offer Retry.

Choose **Chat items** in the conversation menu to browse **Images**, **Files** and
**Links**. Use the eye icon to open an item, tap its name for the full path or
address, or use **Go to message** to see its saved source. **Back to latest**
returns to the ongoing conversation. Use the **Load older items** history icon
below the results to look further back. File card eyes and
inline images still open the same viewers. Copy, save or share supported results
through their icon actions.
SVG attachments use a file card with separate icons to open the SVG viewer and download the original.
For files without an in-app preview, the Open icon asks Android to choose an
installed app. This includes office documents and other file types; Wing does
not maintain a second list of external apps' supported formats. Progress remains
visible during download and handoff, and a missing handler leaves a readable error.
Web-link rows in Chat items follow the destination saved under **App settings →
Open links in**. An image viewer's **Open in browser** action opens the external browser.
The same resource actions work inside Subagent activity, including nested child
traces. Files and images use the child chat returned with the committed saved
window; relative paths retain their exact spelling. A changed child retires the
previous image, file and skill readers, including pending share/save delivery.
Unavailable saved history admits no resource reads. See the
[child transcript recipe](chat-activity.md#driving-it-with-wing-harnesses).

PDF files open directly in the in-app PDF reader (skipping the binary fallback screen) from chat links, Chat items, Library and Files, with icon-only **Open in app**, **Save or share** and **Download** actions in the viewer top bar reusing the downloaded file. PDF load failures offer a contained icon-only Retry with an accessible name while keeping those top-bar actions available. `test/pdf_preview_screen_test.dart` drives rendering, external handoff, sharing, saving, failure and retry; the existing viewer loading state spans the attempt.

## Driving it with Wing harnesses

Run `flutter test --no-pub -j 2 test/chat_outputs_session_test.dart test/chat_outputs_screen_test.dart` for the History control, comparison, changed disk state, refusal and one-file restore.

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/chat_output_test.dart test/chat_outputs_screen_test.dart test/chat_outputs_session_test.dart test/large_chat_outputs_test.dart test/pdf_preview_service_test.dart test/pdf_preview_screen_test.dart test/resource_preview_owner_test.dart test/workspace_library_test.dart
  flutter test --no-pub test/remote_files_client_test.dart test/remote_file_saver_test.dart test/deliverable_attachment_test.dart test/chat_inline_image_test.dart test/workspace_file_read_disposal_test.dart
  flutter test --no-pub test/chat_image_preview_test.dart test/user_message_attachment_test.dart
  flutter test --no-pub test/android_file_delivery_service_test.dart test/media_preview_service_test.dart
  ```

  The large-chat case enters through Chat actions, holds the first read, retries
  the same older cursor, and jumps to an exact source outside the mounted chat
  window. It checks that the jump reuses the immutable saved window without a
  fresh fetch and leaves live history intact. A retired visit rejects the jump.
  If retirement interrupts an older read, Chat items keeps the loaded list and
  asks the user to close and reopen it.
  The Chat items layout cases check compact rows, a filename popup with the exact
  locator, and icon order and reachability at standard and doubled text.
  The image-preview cases pinch landscape and portrait originals and inspect
  pixels beyond their initial bounds in both themes at normal and doubled text.
  Gallery cases cover paging, pinch, panning, retained zoom and failed previews.

- **Android `file-transfer`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py file-transfer --output build/feature-verification/outputs-and-viewers
  ```

- **Android `html`:** the owned-emulator driver exercises its named production-control scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py html --output build/feature-verification/outputs-and-viewers
  ```

## Gotchas

The download suites receive 33 MiB files with and without Content-Length, then
drive a file card through its download and held save picker in both themes.
The card shows progress until the picker settles and reports success only after
a destination is selected. Cancellation and errors remain separate outcomes.

Output discovery is not proof that a viewer loaded its bytes. Preview budgets
are independent of saving; an oversized HTML file can still be saved or shared.
PDF and external OS handlers have separate prerequisites. Retiring a viewer must
prevent late publication into another route.

The isolated Mermaid renderer handles line-break and nonbreaking-space labels;
`scripts/test-diagram-preview.mjs` covers those cases alongside blocked links,
configuration overrides, script execution, external assets and HTML isolation.
Inline images retain their phone-width envelope; sent and deliverable videos
display bounded, scope-cached frame thumbnails (with a play badge and duration)
and open full playback in the native media viewer on tap, falling back cleanly
to a video card when passive, oversized (> 32 MiB), or unavailable.
`test/chat_inline_image_test.dart` opens an SVG from the same reply as a PNG,
checks the viewer's loading state and verifies that preview and download target
the original SVG path. The PNG renders inline while the SVG waits for a tap.

Image, diagram, SVG and HTML preview failures use the shared error appearance.
The embedded viewer also keeps that treatment when its rendering script cannot
load. Preview failure does not remove the original file or its recovery actions.
