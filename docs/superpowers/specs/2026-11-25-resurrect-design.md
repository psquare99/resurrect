# Resurrect — One-Click Windows App Installer Design

**Date:** 2026-11-25
**Status:** Approved for planning

## 1. Purpose & Scope

**Resurrect** is a portable, standalone Windows desktop utility for setting up a PC with a personal list of essential apps in one click.

- **Target environment:** Fresh or existing Windows 10/11 PCs with zero pre-installed third-party runtimes.
- **Entry point:** Double-clicking `resurrect.bat` checks/bootstraps `winget` if missing and launches the native WPF desktop GUI.
- **Personal list management:** Users can search `winget` directly inside the GUI via an **Add App** dialog (e.g., searching `"vlc"`), add results to their personal list (`apps.json`), remove apps, and install all selected apps silently in one click.

Out of scope: custom non-winget URL scrapers, cloud sync, or multi-user profiles.

## 2. Architecture & File Layout

```text
resurrect/
├── resurrect.bat                 # Double-click launcher + winget bootstrapper
├── apps.json                     # Personal app list (auto-created if missing)
├── src/
│   ├── Resurrect.ps1             # Main WPF controller & background runspace orchestration
│   ├── WingetService.ps1         # Pure winget CLI wrapper & output parser
│   ├── AppStore.ps1              # Pure apps.json load/save/add/remove logic
│   ├── MainWindow.xaml           # Main window layout
│   └── AddAppDialog.xaml         # Search & add app modal dialog
└── tests/
    └── Resurrect.Tests.ps1       # Automated unit tests (AppStore + WingetService)
```

### Design Principles
- **Zero external runtimes:** Uses Windows PowerShell 5.1+ and .NET Framework WPF (`PresentationFramework`), both built into Windows 10/11.
- **Separation of concerns:** `AppStore.ps1` and `WingetService.ps1` contain pure, testable functions with no WPF UI dependencies. `Resurrect.ps1` handles UI state, event wiring, and background runspaces.
- **Non-blocking UI:** `winget list`, `winget search`, and `winget install` execute in background PowerShell runspaces and marshal UI updates back via `Dispatcher.Invoke`.

## 3. Data Model (`apps.json`)

`apps.json` stores a JSON array of app entries sorted or ordered as added:

```json
[
  {
    "id": "VideoLAN.VLC",
    "name": "VLC media player"
  }
]
```

- If `apps.json` does not exist on startup, `AppStore.ps1` initializes an empty array `[]` (and creates the file on first save).
- If `apps.json` contains malformed JSON, `AppStore.ps1` copies it to `apps.json.bak.<timestamp>`, surfaces a warning to the user, and initializes an empty list rather than silently discarding data.
- Duplicate entries (case-insensitive match on `id`) are rejected when adding.

## 4. Component Details & Data Flow

### 4.1 `resurrect.bat` (Launcher & Bootstrapper)
1. Checks `winget --version` (redirecting output to `nul`).
2. If `winget` is missing, runs an inline PowerShell bootstrapper that:
   - Downloads `Microsoft.VCLibs.x64.14.00.Desktop.appx` (if not installed) and `Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle` from Microsoft's official `winget-cli` latest release.
   - Installs them via `Add-AppxPackage`.
   - On failure (e.g., offline), prints a clear error message and `pause`s so the user can read it.
3. Launches `powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0src\Resurrect.ps1"` (or visible console only if bootstrap fails).

### 4.2 `src/AppStore.ps1`
- `Get-AppList -Path <string>`: Reads and parses `apps.json`. Handles missing file (`@()`) and corrupt JSON (backup + throw/warn).
- `Save-AppList -Path <string> -Apps <array>`: Writes UTF-8 JSON with consistent formatting.
- `Add-AppEntry -Apps <array> -Id <string> -Name <string>`: Returns updated array or throws/returns duplicate indicator if `Id` already exists (case-insensitive).
- `Remove-AppEntry -Apps <array> -Id <string>`: Removes matching entry by `Id` (case-insensitive).

### 4.3 `src/WingetService.ps1`
- Sets `[Console]::OutputEncoding = [System.Text.Encoding]::UTF8` when invoking `winget`.
- `Parse-WingetTable -Lines <string[]>`: Finds the `---` separator line, determines column start offsets from the header line immediately above it (`Name`, `Id`, `Version`, `Match`/`Source`), strips spinner/progress noise, and returns structured objects (`Name`, `Id`, `Version`, `Source`).
- `Search-WingetApps -Query <string>`: Runs `winget search "<Query>" --accept-source-agreements` and returns parsed results.
- `Get-InstalledWingetIds`: Runs `winget list --accept-source-agreements` and returns a `HashSet[string]` (case-insensitive) of installed package IDs.
- `Install-WingetApp -Id <string>`: Runs `winget install --id "<Id>" -e --silent --accept-package-agreements --accept-source-agreements` and returns `{ Success, ExitCode, Output }`.

### 4.4 `src/MainWindow.xaml` & `src/Resurrect.ps1`
- **Toolbar:**
  - **+ Add App** — Opens `AddAppDialog.xaml`.
  - **Remove Selected** — Removes checked apps from `apps.json` (with confirmation if multiple).
  - **Select All / Deselect All** — Toggles checkboxes.
  - **Refresh Status** — Re-queries `winget list` in the background.
  - **Install Selected** (primary action) — Starts sequential background install of checked apps; switches to **Cancel** while running.
- **App List (`DataGrid` / `ListView`):**
  - Columns: Checkbox (`IsSelected`), `Name`, `Id`, `Status` (`Ready`, `Installed`, `Queued`, `Installing...`, `Done`, `Failed`).
  - On startup/refresh: apps already present in `Get-InstalledWingetIds` are marked `Installed` and unchecked by default; missing apps are checked by default.
- **Progress & Log Panel:**
  - Progress bar (`0..SelectedCount`) + status summary label.
  - Read-only monospace log box showing live command output and exit codes.

### 4.5 `src/AddAppDialog.xaml`
- Search input box (supports pressing `Enter`) + **Search** button.
- Results list (`Name`, `Id`, `Version`, `Source`) populated in the background via `Search-WingetApps`.
- **Add to List** button (enabled when a row is selected) → adds to `apps.json` via `AppStore.ps1`, refreshes the main window list, and shows inline feedback if already in the list.

## 5. Error Handling

- **Offline / winget unavailable:** Clear status message in the log/dialog; UI remains usable without crashing.
- **Partial batch failure:** If an app's `winget install` returns a non-zero exit code (other than "already installed"), mark that row `Failed`, log the exit code and output, and continue to the next selected app.
- **Cancellation:** Clicking **Cancel** sets a cancellation flag checked between installs (and terminates any active child process if safe) and marks remaining queued items back to `Ready`.
- **Elevation:** Apps requiring UAC elevation trigger Windows' normal UAC prompt when `winget` runs their installer; failures due to cancelled UAC are caught and reported as `Failed`.

## 6. Testing & Verification

1. **Automated Unit Tests (`tests/Resurrect.Tests.ps1`):**
   - `AppStore.ps1`: missing file handling, save & reload round-trip, duplicate ID rejection (case-insensitive), removal, and corrupt JSON backup behavior.
   - `WingetService.ps1`: `Parse-WingetTable` with realistic `winget search` and `winget list` outputs (including spinner lines, truncated columns, missing `Source` column, and Unicode characters), plus `Install-WingetApp` command/exit-code handling.
2. **Live Smoke Test:**
   - Launch `resurrect.bat` on the target Windows PC.
   - Verify `winget` check passes and installed status loads cleanly.
   - Open **+ Add App**, search `"vlc"`, verify `VideoLAN.VLC` appears, add it to `apps.json`, and verify it persists across restart.
