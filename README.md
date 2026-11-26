# Resurrect

A standalone Windows utility for setting up a PC from a personal app list. It runs a small local PowerShell HTTP server and opens the management UI in Microsoft Edge (or your default browser) — no WPF runtime, Node.js, Python, or third-party packages required.

## Usage

1. Double-click **`resurrect.bat`**. It installs `winget` automatically if it is missing, then starts the local server and opens the browser UI.
2. Use **+ Add Apps** to pick curated starter packs, search winget or GitHub Releases, or add a custom `npm`, `pip`, or PowerShell-script entry.
3. Select the apps you want and click **Install Selected**. Updates are upgraded automatically; failed installs can be retried.
4. Use **Export** / **Import** to move your list (including custom commands) to another PC.
5. Click **Quit** in the header when you are done. Reloading or closing a tab does not stop the server; it also exits automatically after a few minutes of inactivity.

The app list is stored next to `resurrect.bat` in `apps.json`. Changes are written atomically, and a malformed file is backed up rather than overwritten.

## Supported app types

| Type | Install behaviour |
| --- | --- |
| `winget` | `winget install` / `winget upgrade` with live progress |
| `github` | Downloads the best matching Windows release asset from GitHub Releases |
| `npm` | `npm install -g <validated-package>` |
| `pip` | `python -m pip install --upgrade <validated-package>` |
| `script` | Runs the saved PowerShell install command |

## Manual start

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\src\Resurrect.ps1
```

Useful switches:

- `-NoBrowser` — start the server without opening a browser.
- `-Port 12345` — bind to a specific loopback port (default: pick a free port).

The server only listens on `127.0.0.1`. A random per-launch token is injected into the page and required on every API call, so other websites cannot drive the local API.

If the server fails to start, diagnostics are written to `%TEMP%\resurrect-startup.log`.

## Repository layout

```text
resurrect.bat                 Double-click launcher / winget bootstrapper
apps.json                     Personal app list
src/
  Resurrect.ps1               Entry point; wires modules and starts the server
  WebServer.ps1               Local HTTP API, static UI, async job orchestration
  AppStore.ps1                apps.json load/save/merge/remove helpers
  WingetService.ps1           winget CLI parsing, search, install, upgrade, snapshot
  ScriptService.ps1           npm/pip/script install and check helpers
  GitHubService.ps1           GitHub search and release installer
  Catalog.ps1                 Curated starter packs
  web/                        Browser UI (HTML, CSS, JavaScript)
tests/
  Resurrect.Tests.ps1         Pester tests
```

`src/MainWindow.xaml` and `src/AddAppDialog.xaml` are legacy WPF files retained for reference; they are not used by the current UI.

## Tests

Run the automated unit tests with Windows PowerShell's built-in Pester:

```powershell
Invoke-Pester -Script .\tests\Resurrect.Tests.ps1
```
