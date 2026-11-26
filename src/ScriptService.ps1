<#
.SYNOPSIS
    CLI, npm, pip, and custom PowerShell script installer helpers + PATH refresh.
#>

function Update-SessionPath {
    $machinePath = [System.Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [System.Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    $candidates = @()
    if ($machinePath) { $candidates += ($machinePath -split ';') }
    if ($userPath) { $candidates += ($userPath -split ';') }
    $candidates += @(
        (Join-Path $env:USERPROFILE '.local\bin'),
        (Join-Path $env:APPDATA 'npm')
    )

    foreach ($p in $candidates) {
        $trimmed = if ($p) { $p.Trim() } else { '' }
        if (-not [string]::IsNullOrWhiteSpace($trimmed) -and $seen.Add($trimmed)) {
            [void]$parts.Add($trimmed)
        }
    }

    $env:PATH = ($parts -join ';')
    return $env:PATH
}

function Invoke-PowerShellSnippet {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Command,

        [scriptblock]$OnOutput
    )

    # Merge all streams inside the child so one pipe carries both stdout and stderr.
    # Reading two pipes sequentially can deadlock when the child fills the stderr buffer.
    $wrapped = "& {`r`n$Command`r`n} 2>&1"
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($wrapped))

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded"
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $false
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()

    $lines = New-Object 'System.Collections.Generic.List[string]'
    while (-not $proc.StandardOutput.EndOfStream) {
        $line = $proc.StandardOutput.ReadLine()
        if ($null -ne $line) {
            [void]$lines.Add($line)
            if ($OnOutput) { & $OnOutput $line }
        }
    }

    $proc.WaitForExit()

    return [PSCustomObject]@{
        ExitCode = $proc.ExitCode
        Lines    = @($lines)
    }
}

function Test-PackageIdForType {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Type,

        [Parameter(Mandatory = $true)]
        [string]$Id
    )

    switch ($Type.ToLowerInvariant()) {
        'npm' {
            # Allows scoped packages such as @scope/name, but no shell metacharacters.
            return ($Id -match '^(@[A-Za-z0-9][A-Za-z0-9._-]*/)?[A-Za-z0-9][A-Za-z0-9._-]*$')
        }
        'pip' {
            return ($Id -match '^[A-Za-z0-9][A-Za-z0-9._-]*$')
        }
        default {
            return $true
        }
    }
}

function Assert-PackageIdForType {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Type,

        [Parameter(Mandatory = $true)]
        [string]$Id
    )

    if (-not (Test-PackageIdForType -Type $Type -Id $Id)) {
        throw "Invalid $Type package id '$Id'."
    }
}

function Resolve-AppInstallCommand {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Type,

        [Parameter(Mandatory = $true)]
        [string]$Id,

        [string]$InstallCommand = ''
    )

    Assert-PackageIdForType -Type $Type -Id $Id

    switch ($Type.ToLowerInvariant()) {
        'npm' {
            return "npm install -g $Id"
        }
        'pip' {
            return "python -m pip install --upgrade $Id"
        }
        'script' {
            if ([string]::IsNullOrWhiteSpace($InstallCommand)) {
                throw "Custom script app '$Id' is missing an installCommand."
            }
            return $InstallCommand
        }
        default {
            throw "Unsupported custom installer type '$Type'."
        }
    }
}

function Resolve-AppCheckCommand {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Type,

        [Parameter(Mandatory = $true)]
        [string]$Id,

        [string]$CheckCommand = ''
    )

    if (-not [string]::IsNullOrWhiteSpace($CheckCommand)) {
        return $CheckCommand
    }

    Assert-PackageIdForType -Type $Type -Id $Id

    switch ($Type.ToLowerInvariant()) {
        'npm' { return "npm list -g $Id --depth=0" }
        'pip' { return "python -m pip show $Id" }
        default { return '' }
    }
}

function Test-CustomAppInstalled {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Type,

        [Parameter(Mandatory = $true)]
        [string]$Id,

        [string]$CheckCommand = ''
    )

    $cmd = Resolve-AppCheckCommand -Type $Type -Id $Id -CheckCommand $CheckCommand
    if ([string]::IsNullOrWhiteSpace($cmd)) {
        return $false
    }

    try {
        $res = Invoke-PowerShellSnippet -Command $cmd
        return ($res.ExitCode -eq 0)
    } catch {
        return $false
    }
}

function Install-CustomApp {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Type,

        [Parameter(Mandatory = $true)]
        [string]$Id,

        [string]$InstallCommand = '',

        [scriptblock]$OnOutput
    )

    Update-SessionPath | Out-Null
    $cmd = Resolve-AppInstallCommand -Type $Type -Id $Id -InstallCommand $InstallCommand
    $res = Invoke-PowerShellSnippet -Command $cmd -OnOutput $OnOutput
    Update-SessionPath | Out-Null

    $outputText = ($res.Lines -join "`r`n").Trim()
    $isSuccess = ($res.ExitCode -eq 0)
    $hint = ''
    if (-not $isSuccess) {
        if ($outputText -match 'is not recognized as the name of a cmdlet') {
            $hint = 'Required runtime (e.g., Node.js/Python) is not on PATH yet. Install it first or restart Resurrect.'
        } else {
            $hint = "Exit code $($res.ExitCode). Expand Logs for details."
        }
    }

    return [PSCustomObject]@{
        Success  = $isSuccess
        ExitCode = $res.ExitCode
        Output   = $outputText
        Hint     = $hint
    }
}
