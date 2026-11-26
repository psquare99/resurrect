@echo off
setlocal

where winget >nul 2>&1
if %errorlevel% neq 0 goto :bootstrap

winget --version >nul 2>&1
if %errorlevel% neq 0 goto :bootstrap

goto :launch

:bootstrap
echo winget was not found on this PC. Bootstrapping Microsoft App Installer...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference = 'Stop'; " ^
  "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " ^
  "$arch = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITEW6432'); " ^
  "if (-not $arch) { $arch = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITECTURE') }; " ^
  "$vcArch = if ($arch -eq 'ARM64') { 'arm64' } elseif ($arch -eq 'X86') { 'x86' } else { 'x64' }; " ^
  "$vclibs = Join-Path $env:TEMP ('Microsoft.VCLibs.' + $vcArch + '.14.00.Desktop.appx'); " ^
  "$bundle = Join-Path $env:TEMP 'Microsoft.DesktopAppInstaller.msixbundle'; " ^
  "if (-not (Get-AppxPackage -Name 'Microsoft.VCLibs.140.00.UWPDesktop' -ErrorAction SilentlyContinue)) { " ^
  "  Write-Host ('Downloading ' + $vcArch + ' VCLibs dependency...'); " ^
  "  Invoke-WebRequest -Uri ('https://aka.ms/Microsoft.VCLibs.' + $vcArch + '.14.00.Desktop.appx') -OutFile $vclibs -UseBasicParsing; " ^
  "  Add-AppxPackage -Path $vclibs; " ^
  "  Remove-Item $vclibs -Force -ErrorAction SilentlyContinue; " ^
  "} " ^
  "Write-Host 'Downloading Microsoft App Installer (winget)...'; " ^
  "Invoke-WebRequest -Uri 'https://aka.ms/getwinget' -OutFile $bundle -UseBasicParsing; " ^
  "Add-AppxPackage -Path $bundle; " ^
  "Remove-Item $bundle -Force -ErrorAction SilentlyContinue"

if %errorlevel% neq 0 (
    echo.
    echo Failed to install winget automatically. Make sure you are connected to the internet and try again.
    pause
    exit /b 1
)

:launch
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0src\Resurrect.ps1"
endlocal
