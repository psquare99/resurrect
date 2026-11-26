# Resurrect — Design (current implementation)

**Date:** 2026-11-25
**Updated:** 2026-11-26
**Status:** Implemented (browser UI rewrite)

## 1. Purpose & Scope

Resurrect is a portable Windows utility for setting up a PC from a personal list of apps and CLI tools. It runs with stock Windows PowerShell 5.1 and needs no third-party runtime.

- **Entry point:** `resurrect.bat` bootstraps `winget` if absent, then starts `src/Resurrect.ps1`.
- **UI:** A local HTTP server serves a browser UI in Microsoft Edge app mode (or the default browser). The UI polls `/api/state` for live status, progress, and logs.
- **Personal list:** `apps.json` holds the saved apps, including custom install/check commands.
- **Installers:** winget, GitHub Releases, npm, pip, and arbitrary PowerShell script entries.

Out of scope: cloud sync, multi-user profiles, and remote access. The server binds only to `127.0.0.1`.

## 2. Architecture

```text
resurrect.bat
  └─ src/Resurrect.ps1               Entry point / module wiring
       └─ src/WebServer.ps1          HttpListener, API routing, static UI
            ├─ src/AppStore.ps1      JSON persistence and merging
            ├─ src/WingetService.ps1 winget search/list/upgrade/install/snapshot
            ├─ src/ScriptService.ps1 npm/pip/script commands
            ├─ src/GitHubService.ps1 release lookup and installer
            └─ src/Catalog.ps1       curated starter packs
       └─ src/web/                   index.html, styles.css, app.js
```

Long-running work (status refresh, searches, snapshot, install batches) runs in separate PowerShell runspaces. The server tracks their handles, ends/disposes them, and logs errors.

## 3. Security model

- The listener is bound to `127.0.0.1` only.
- A random 32-hex-character token is generated per launch, injected into `index.html`, and required in the `X-Resurrect-Token` header on every API call.
- API requests validate `Host` and optional `Origin` / `Sec-Fetch-Site` headers, and require `Content-Type: application/json` for JSON bodies.
- Request bodies are capped at 1 MiB; 500 responses contain generic text and details go to the in-app log.
- npm and pip IDs are validated before being interpolated into commands. GitHub repository names and asset file names are validated; archive entries are checked for path traversal.
- `apps.json` is written via a temp file plus atomic replace, and mutations are serialized under a lock.

## 4. App state machine

Each saved app is a synchronized hashtable with `id`, `name`, `category`, `type`, `installCommand`, `checkCommand`, `status`, `availableVersion`, and `errorHint`.

Statuses: `Ready`, `Installed`, `UpdateAvailable`, `Queued`, `Installing`, `Done`, `Failed`.

Before a batch starts, the server records each item's original status. Apps that were `UpdateAvailable` are installed with `winget upgrade`; explicit `mode: "upgrade"` upgrades everything eligible. Cancellation restores queued items to their prior status and version. Refresh never overwrites active `Installing` / `Queued` items.

## 5. Lifetime

The UI heartbeats `/api/ping` every three seconds; every API request refreshes the last-activity timestamp. The server exits after a few minutes without activity, or immediately when the **Quit** button posts `/api/shutdown`. Reloading or closing a tab does not shut it down.

## 6. Verification

Pester 3.4 tests cover persistence, winget parsing/install results, catalog, app merging, CLI command validation, GitHub asset selection, and WebServer helper behaviour. A local smoke harness starts the server on a fixed loopback port and verifies token injection, authenticated state/catalog/ping, add/remove, and shutdown.
