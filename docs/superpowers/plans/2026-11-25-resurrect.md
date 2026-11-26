# Resurrect Implementation Plan (current state)

**Goal:** Resurrect starts from a batch file, bootstraps `winget`, serves a secure local browser UI, and installs a personal list of apps with live progress.

**Architecture:** Windows Batch → Windows PowerShell 5.1 → `HttpListener` on loopback → browser UI in `src/web/`. Long operations run in tracked background runspaces. App data lives in `apps.json` next to the launcher.

**Spec:** [2026-11-25-resurrect-design.md](../specs/2026-11-25-resurrect-design.md)

## Completed

- [x] `resurrect.bat` checks/bootstraps winget and launches PowerShell.
- [x] `src/Resurrect.ps1` wires modules and accepts `-NoBrowser` / `-Port`.
- [x] `src/AppStore.ps1` loads, saves atomically, merges, and removes entries; preserves custom command fields and backs up malformed JSON.
- [x] `src/WingetService.ps1` parses search/list/upgrade tables, installs, upgrades, and snapshots installed apps.
- [x] `src/ScriptService.ps1` supports script/npm/pip apps with strict package-ID validation and single-pipe process output.
- [x] `src/GitHubService.ps1` searches repos, selects architecture-aware Windows release assets, and safely extracts/downloads them.
- [x] `src/Catalog.ps1` provides curated starter packs.
- [x] `src/WebServer.ps1` serves the UI and API with per-launch CSRF token, host/origin checks, body limits, generic errors, serialized state, upgrade-aware batches, and runspace cleanup.
- [x] `src/web/` provides catalogs, searches, add/remove, install/cancel/retry, export/import, progress, logs, themes, and explicit Quit.
- [x] `tests/Resurrect.Tests.ps1` covers the pure logic; all tests pass with Pester 3.4.0.

## Follow-up candidates

- [ ] Add a first-run welcome/tour in the browser UI.
- [ ] Add optional per-app install arguments to the profile format.
- [ ] Replace `Invoke-WebRequest` download logic with BITS for resumable GitHub downloads.
- [ ] Remove the legacy WPF XAML files once historical reference is no longer needed.
