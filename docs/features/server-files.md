# Browse and manage server files

Browse directories within the captured connection and profile, open and download files, create folders, upload files from Android, delete files or folders, edit UTF-8 text files in place with changed-file conflict checks, and recover from failed operations.

Feature ID: `server-files`.

## Sub-features

- `server-files.browse` — List folders and files via stock `GET /api/files` (with default folder discovery via `GET /api/fs/default-cwd`), step back through visited folders on Back until returning to the landing folder (then return to the previous screen), track changed `(size, mtime, stamp)` fingerprints via lightweight `GET /api/fs/stat`, and preview or download files via `GET /api/fs/read-text` and `GET /api/fs/download`.
- `server-files.select` — Choose a project folder in `ProjectFolderPickerDialog` (with system Back stepping through visited folders to the landing folder before closing) or pick a server file/folder for composer `@` references.
- `server-files.mutate` — Create folders (`POST /api/files/mkdir`), upload device files (`POST /api/files/upload`, showing immediate pulsating `StudioOperationBanner` feedback that settles to a 5-second auto-dismissing green confirmation), rename files or folders in place (`POST /api/fs/rename` when `/api/status` reports `fs_rename: true`), delete files or folders recursively (`DELETE /api/files`), edit UTF-8 text files (`POST /api/fs/write-text`) with pre-write `GET /api/fs/stat` conflict checks, and recover from failed operations.

## How to get to it (user POV)

- Open **Files** from a project's action menu (`Project actions` → **Files**) to browse that project's folder without requiring an active chat session.
- Open **Files** from **Chat actions** (`⋮`) in a conversation to browse, preview, upload, delete, or edit files in the chat's working directory.
- Open the server folder picker while creating or editing a project, or use a composer `@` reference to attach a server file or folder.

## Driving it with Wing harnesses

Preconditions: use the [shared baseline](../FEATURE_MAP.md#baseline-preconditions). Use the [verification workflow](../../.agents/skills/verify-wing/SKILL.md) for launch, readiness, evidence and cleanup.

- **Host boundary:** run the focused suites below; their supplied transport/platform responses limit the proof.

  ```sh
  flutter test --no-pub test/server_files_repository_test.dart test/server_files_browser_test.dart test/server_files_workspace_test.dart test/project_folder_picker_test.dart
  ```

- **Android `file-transfer`:** the owned-emulator driver exercises chat attachment and file download/save transfer scenarios. Require the strict receipt and [shared proof rules](../FEATURE_MAP.md#driving-and-proof); read the completed names to establish which paths ran.

  ```sh
  python3 scripts/test_nightly_native.py file-transfer --output build/feature-verification/server-files
  ```

## Gotchas

- Server filesystem operations belong to the captured connection and profile. Project-level file viewing omits `session_id`; chat-scoped operations pass the saved `session_id`.
- In-place rename requires stock `/api/status` `fs_rename: true` (`POST /api/fs/rename`); Wing does not simulate rename/move via copy and delete when unsupported (`501`).
- Android `file-transfer` verifies chat file transfer flows and does not by itself exercise the full `Files` workspace (directory listing, folder creation, device uploads, recursive deletion, in-place text edits, or changed-file stat checks).
