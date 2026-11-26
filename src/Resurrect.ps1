<#
.SYNOPSIS
    Main entry point for Resurrect (PowerShell local server + browser UI).
#>

param(
    [switch]$NoBrowser,

    [int]$Port = 0
)

# The launcher hides this console, so keep a per-launch diagnostic trail for
# startup failures (missing modules, parse errors, etc.).
$startupLogPath = Join-Path $env:TEMP 'resurrect-startup.log'
function Write-ResurrectStartupLog {
    param([string]$Message)
    try {
        Add-Content -LiteralPath $startupLogPath -Value "$(Get-Date -Format 'o') $Message" -ErrorAction Stop
    } catch {
        # Logging must never prevent startup or obscure the original error.
    }
}
Write-ResurrectStartupLog -Message 'Starting Resurrect...'

try {
    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
    $rootDir = Split-Path -Parent $scriptDir

    $modules = @(
        'AppStore.ps1',
        'WingetService.ps1',
        'ScriptService.ps1',
        'GitHubService.ps1',
        'Catalog.ps1',
        'WebServer.ps1'
    )
    foreach ($module in $modules) {
        $modulePath = Join-Path $scriptDir $module
        if (-not (Test-Path -LiteralPath $modulePath -PathType Leaf)) {
            throw "Required module is missing: $modulePath"
        }
        . $modulePath
    }

    Start-ResurrectWebServer -RootDir $rootDir -ScriptDir $scriptDir -NoBrowser:$NoBrowser -Port $Port
} catch {
    Write-ResurrectStartupLog -Message "Startup failed: $($_.Exception.Message)`r`n$($_ | Out-String)"
    Write-Error $_
    exit 1
}

Write-ResurrectStartupLog -Message 'Resurrect server stopped.'
