# Resurrect Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build **Resurrect**, a standalone Windows desktop utility launched via `resurrect.bat` that bootstraps `winget` if missing, lets the user search and manage their personal app list in `apps.json`, and installs selected apps silently in one click.

**Architecture:** `resurrect.bat` ensures `winget` is available and launches `src/Resurrect.ps1` (PowerShell 5.1+ STA + WPF XAML). Business logic is isolated in two pure modules—`src/AppStore.ps1` (JSON persistence) and `src/WingetService.ps1` (`winget` CLI invocation and fixed-width table parsing)—while `src/Resurrect.ps1` binds `src/MainWindow.xaml` and `src/AddAppDialog.xaml` and runs `winget` operations in background runspaces.

**Tech Stack:** Windows Batch, Windows PowerShell 5.1+, .NET Framework WPF (`PresentationFramework`, `PresentationCore`, `WindowsBase`), `winget`, Pester 3.4.0.

**Spec:** [docs/superpowers/specs/2026-11-25-resurrect-design.md](../specs/2026-11-25-resurrect-design.md)

## Global Constraints

- Zero third-party runtimes: must run on stock Windows 10/11 PowerShell 5.1+ and .NET Framework WPF.
- `src/AppStore.ps1` and `src/WingetService.ps1` must have zero WPF dependencies so they can be unit-tested headlessly.
- `apps.json` lives next to `resurrect.bat` as a UTF-8 JSON array of `{ "id": "...", "name": "..." }`.
- Tests must pass using Windows PowerShell's built-in Pester 3.4.0 (`Invoke-Pester`).

## Review Focus

1. Missing or empty `apps.json` initializes as an empty list `@()` without throwing.
2. Malformed `apps.json` is backed up to `apps.json.bak.<timestamp>` and surfaces a clear error/warning instead of silently overwriting.
3. Duplicate app IDs (case-insensitive) are rejected when adding to the list.
4. `winget` output with progress spinner lines (`-`, `\`, `|`, `/`), blank lines, or missing trailing `Source` column parses cleanly without index-out-of-range errors.
5. Non-zero `winget install` exit codes return `{ Success = $false; ExitCode = ...; Output = ... }` without throwing, allowing batch installs to continue.

---

### Task 1: AppStore Module (`src/AppStore.ps1`)

**Files:**
- Create: `src/AppStore.ps1`
- Test: `tests/Resurrect.Tests.ps1`

**Interfaces:**
- Produces:
  - `Get-AppList -Path <string>` -> `[PSCustomObject[]]` (each has `id`, `name`)
  - `Save-AppList -Path <string> -Apps <object[]>` -> `$null` (writes UTF-8 JSON)
  - `Add-AppEntry -Apps <object[]> -Id <string> -Name <string>` -> `[PSCustomObject[]]` (throws on empty/duplicate `Id`)
  - `Remove-AppEntry -Apps <object[]> -Id <string>` -> `[PSCustomObject[]]`

- [ ] **Step 1: Write failing tests for `AppStore.ps1` in `tests/Resurrect.Tests.ps1`**
  - Test missing file returns empty array `@()`.
  - Test `Save-AppList` + `Get-AppList` round-trip preserves `id` and `name`.
  - Test `Add-AppEntry` appends new app and rejects case-insensitive duplicate `id`.
  - Test `Remove-AppEntry` removes matching `id` (case-insensitive) and leaves others intact.
  - Test malformed JSON creates `apps.json.bak.*` backup and throws a descriptive error.

- [ ] **Step 2: Run Pester to verify tests fail**
  - Run: `Invoke-Pester -Script .\tests\Resurrect.Tests.ps1`

- [ ] **Step 3: Implement `src/AppStore.ps1`**
  - Implement `Get-AppList`, `Save-AppList`, `Add-AppEntry`, `Remove-AppEntry` with UTF-8 encoding (`[System.IO.File]::WriteAllText` / `ReadAllText`) and PowerShell 5.1 array-wrapping safety (`@(...)`).

- [ ] **Step 4: Run Pester to verify Task 1 tests pass**
  - Run: `Invoke-Pester -Script .\tests\Resurrect.Tests.ps1`

- [ ] **Step 5: Commit Task 1**

---

### Task 2: WingetService Module (`src/WingetService.ps1`)

**Files:**
- Create: `src/WingetService.ps1`
- Modify: `tests/Resurrect.Tests.ps1`

**Interfaces:**
- Produces:
  - `ConvertFrom-WingetTable -Lines <string[]>` -> `[PSCustomObject[]]` (`Name`, `Id`, `Version`, `Source`)
  - `Search-WingetApps -Query <string>` -> `[PSCustomObject[]]`
  - `Get-InstalledWingetIds` -> `[System.Collections.Generic.HashSet[string]]` (case-insensitive)
  - `Install-WingetApp -Id <string>` -> `[PSCustomObject]` (`Success`, `ExitCode`, `Output`)

- [ ] **Step 1: Add failing tests for `WingetService.ps1` to `tests/Resurrect.Tests.ps1`**
  - Test `ConvertFrom-WingetTable` with typical `winget search` output (including spinner chars, `Match` column, `Source` column).
  - Test `ConvertFrom-WingetTable` with `winget list` output where some rows lack `Available` / `Source` values.
  - Test `ConvertFrom-WingetTable` with empty/no-results output returns `@()`.
  - Test `Install-WingetApp` returns `Success = $true` on exit code `0` and `Success = $false` with `ExitCode` on non-zero exit code (mocking the runner).

- [ ] **Step 2: Run Pester to verify new tests fail**
  - Run: `Invoke-Pester -Script .\tests\Resurrect.Tests.ps1`

- [ ] **Step 3: Implement `src/WingetService.ps1`**
  - Implement `ConvertFrom-WingetTable`, `Search-WingetApps`, `Get-InstalledWingetIds`, `Install-WingetApp` with UTF-8 console encoding and safe substring bounds.

- [ ] **Step 4: Run Pester to verify all unit tests pass**
  - Run: `Invoke-Pester -Script .\tests\Resurrect.Tests.ps1`

- [ ] **Step 5: Commit Task 2**

---

### Task 3: WPF GUI (`src/MainWindow.xaml`, `src/AddAppDialog.xaml`, `src/Resurrect.ps1`)

**Files:**
- Create: `src/MainWindow.xaml`
- Create: `src/AddAppDialog.xaml`
- Create: `src/Resurrect.ps1`

**Interfaces:**
- Consumes: `src/AppStore.ps1`, `src/WingetService.ps1`

- [ ] **Step 1: Create `src/MainWindow.xaml`**
  - Clean modern light/neutral WPF layout: header title, toolbar (**+ Add App**, **Remove Selected**, **Select All**, **Deselect All**, **Refresh Status**, primary **Install Selected** / **Cancel**), `DataGrid` with Checkbox + Name + Id + Status, progress bar + status text, and collapsible/compact output log `TextBox`.

- [ ] **Step 2: Create `src/AddAppDialog.xaml`**
  - Modal dialog: search `TextBox` (with Enter key support) + **Search** button, status label, results `DataGrid` (`Name`, `Id`, `Version`, `Source`), **Add to List** and **Close** buttons.

- [ ] **Step 3: Create `src/Resurrect.ps1`**
  - Load `PresentationFramework`, `AppStore.ps1`, `WingetService.ps1`.
  - Load `apps.json` from repo root (handle corrupt JSON with a `MessageBox` warning).
  - Run `Get-InstalledWingetIds` in a background runspace on startup/refresh, updating `Status` (`Installed` vs `Ready`) and default checkbox state (`$false` if installed, `$true` if missing).
  - Implement **+ Add App** modal workflow: background `Search-WingetApps`, add selected item via `Add-AppEntry` + `Save-AppList`, refresh main grid.
  - Implement **Install Selected** sequential background queue with cancellation support (`$script:CancelRequested`), per-row status updates (`Queued` -> `Installing...` -> `Done` / `Failed`), progress bar, and live log output.

- [ ] **Step 4: Verify XAML & script syntax load cleanly**
  - Run a headless PowerShell check that parses `MainWindow.xaml`, `AddAppDialog.xaml`, and dot-sources/syntax-checks `Resurrect.ps1`.

- [ ] **Step 5: Commit Task 3**

---

### Task 4: Launcher & Bootstrapper (`resurrect.bat`, `apps.json`, `README.md`)

**Files:**
- Create: `resurrect.bat`
- Create: `apps.json`
- Create: `README.md`

- [ ] **Step 1: Create `resurrect.bat`**
  - Check `where winget >nul 2>&1` and `winget --version >nul 2>&1`.
  - If missing, invoke inline PowerShell to download `Microsoft.VCLibs.x64.14.00.Desktop.appx` (if missing) and `Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle` from Microsoft's latest `winget-cli` GitHub release and install via `Add-AppxPackage`, pausing on error.
  - Launch `powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0src\Resurrect.ps1"`.

- [ ] **Step 2: Create starter `apps.json` and concise `README.md`**
  - `apps.json`: empty array `[]` (or clean starter template—keep `[]` so user builds their own list via **+ Add App** as requested).
  - `README.md`: 10-line quick-start explaining double-clicking `resurrect.bat` and using **+ Add App** / **Install Selected**.

- [ ] **Step 3: Commit Task 4**

---

### Task 5: End-to-End Verification & Smoke Test

- [ ] **Step 1: Run full Pester test suite**
  - Run: `Invoke-Pester -Script .\tests\Resurrect.Tests.ps1` and verify 0 failures.

- [ ] **Step 2: Verify `winget` integration and GUI launch**
  - Test `Search-WingetApps -Query "vlc"` directly from PowerShell to confirm live parsing returns `VideoLAN.VLC`.
  - Launch `resurrect.bat` briefly or verify `Resurrect.ps1` initializes without errors.

- [ ] **Step 3: Final `git status` check**
  - Ensure working tree is clean and all files are committed.
