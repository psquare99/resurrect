# Resurrect

A standalone Windows desktop utility to install your essential apps and CLI tools in one click via `winget`.

## Usage

1. Double-click **`resurrect.bat`** (automatically installs `winget` if missing on a fresh Windows PC).
2. Click **+ Add App** to search `winget` (e.g., `vlc`, `git`, `antigravity`) and add programs to your personal list (`apps.json`).
3. Check the apps you want and click **Install Selected** to install them silently.

## Tests

Run the automated unit tests with Windows PowerShell's built-in Pester:

```powershell
Invoke-Pester -Script .\tests\Resurrect.Tests.ps1
```
