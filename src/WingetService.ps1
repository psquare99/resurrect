<#
.SYNOPSIS
    Pure winget CLI wrapper and table parser for Resurrect.
#>

function Invoke-WingetCommand {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,

        [scriptblock]$OnLine
    )

    if ($OnLine) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'winget'
        $psi.Arguments = ($Arguments | ForEach-Object {
            if ($_ -match '\s') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
        }) -join ' '
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        [void]$proc.Start()

        $lines = New-Object 'System.Collections.Generic.List[string]'
        $sb = New-Object System.Text.StringBuilder
        $reader = $proc.StandardOutput
        $buf = New-Object char[] 256

        while (($read = $reader.Read($buf, 0, $buf.Length)) -gt 0) {
            for ($i = 0; $i -lt $read; $i++) {
                $ch = $buf[$i]
                if ($ch -eq "`r" -or $ch -eq "`n") {
                    if ($sb.Length -gt 0) {
                        $segment = $sb.ToString()
                        [void]$sb.Clear()
                        [void]$lines.Add($segment)
                        & $OnLine $segment
                    }
                } else {
                    [void]$sb.Append($ch)
                }
            }
        }

        if ($sb.Length -gt 0) {
            $segment = $sb.ToString()
            [void]$lines.Add($segment)
            & $OnLine $segment
        }

        $errText = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        if (-not [string]::IsNullOrWhiteSpace($errText)) {
            foreach ($errLine in ($errText -split "`r?`n")) {
                if (-not [string]::IsNullOrWhiteSpace($errLine)) {
                    [void]$lines.Add($errLine)
                    & $OnLine $errLine
                }
            }
        }

        return [PSCustomObject]@{
            ExitCode = $proc.ExitCode
            Lines    = @($lines)
        }
    }

    $prevEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        $rawOutput = & winget @Arguments 2>&1
        $exitCode = $LASTEXITCODE
    } finally {
        [Console]::OutputEncoding = $prevEncoding
    }

    $lines = @($rawOutput | ForEach-Object {
        if ($null -ne $_) { $_.ToString() }
    })

    return [PSCustomObject]@{
        ExitCode = $exitCode
        Lines    = $lines
    }
}

function Get-WingetField {
    param(
        [string]$Line,
        [int]$Start,
        [int]$End
    )

    if ([string]::IsNullOrEmpty($Line) -or $Start -lt 0 -or $Start -ge $Line.Length) {
        return ''
    }

    $actualEnd = if ($End -lt 0 -or $End -gt $Line.Length) { $Line.Length } else { $End }
    if ($actualEnd -le $Start) {
        return ''
    }

    return $Line.Substring($Start, $actualEnd - $Start).Trim()
}

function ConvertFrom-WingetTable {
    param(
        [AllowEmptyCollection()]
        [string[]]$Lines = @()
    )

    if (-not $Lines -or $Lines.Count -lt 3) {
        return @()
    }

    $sepIndex = -1
    for ($i = 1; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^\s*-{5,}\s*$') {
            $sepIndex = $i
            break
        }
    }

    if ($sepIndex -lt 1) {
        return @()
    }

    $headerLine = $Lines[$sepIndex - 1]
    $headerMatches = [regex]::Matches($headerLine, '\S+')
    if ($headerMatches.Count -lt 2) {
        return @()
    }

    $columns = @()
    for ($c = 0; $c -lt $headerMatches.Count; $c++) {
        $start = $headerMatches[$c].Index
        $end = if ($c + 1 -lt $headerMatches.Count) { $headerMatches[$c + 1].Index } else { -1 }
        $columns += [PSCustomObject]@{
            Name  = $headerMatches[$c].Value
            Start = $start
            End   = $end
        }
    }

    $nameCol = $columns | Where-Object { $_.Name -eq 'Name' } | Select-Object -First 1
    $idCol = $columns | Where-Object { $_.Name -eq 'Id' } | Select-Object -First 1
    $verCol = $columns | Where-Object { $_.Name -eq 'Version' } | Select-Object -First 1
    $availCol = $columns | Where-Object { $_.Name -eq 'Available' } | Select-Object -First 1
    $srcCol = $columns | Where-Object { $_.Name -eq 'Source' } | Select-Object -First 1

    if (-not $nameCol -or -not $idCol) {
        return @()
    }

    $results = @()
    for ($i = $sepIndex + 1; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i]
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }
        if ($line -match '^\s*[-\\|/]+\s*$') {
            continue
        }
        if ($line.Length -le $idCol.Start) {
            continue
        }

        $idVal = Get-WingetField -Line $line -Start $idCol.Start -End $idCol.End
        if ([string]::IsNullOrWhiteSpace($idVal)) {
            continue
        }

        $nameVal = Get-WingetField -Line $line -Start $nameCol.Start -End $nameCol.End
        $verVal = if ($verCol) { Get-WingetField -Line $line -Start $verCol.Start -End $verCol.End } else { '' }
        $availVal = if ($availCol) { Get-WingetField -Line $line -Start $availCol.Start -End $availCol.End } else { '' }
        $srcVal = if ($srcCol) { Get-WingetField -Line $line -Start $srcCol.Start -End $srcCol.End } else { '' }

        $results += [PSCustomObject]@{
            Name      = $nameVal
            Id        = $idVal
            Version   = $verVal
            Available = $availVal
            Source    = $srcVal
        }
    }

    return $results
}

function Search-WingetApps {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Query
    )

    $trimmed = $Query.Trim()
    if ([string]::IsNullOrWhiteSpace($trimmed)) {
        return @()
    }

    $res = Invoke-WingetCommand -Arguments @('search', $trimmed, '--accept-source-agreements')
    $rows = ConvertFrom-WingetTable -Lines $res.Lines
    return $rows
}

function Get-InstalledWingetApps {
    $res = Invoke-WingetCommand -Arguments @('list', '--accept-source-agreements')
    $rows = ConvertFrom-WingetTable -Lines $res.Lines
    return @($rows | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Id) })
}

function Get-InstalledWingetIds {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $rows = Get-InstalledWingetApps
    foreach ($row in $rows) {
        [void]$set.Add($row.Id)
    }
    return ,$set
}

function Get-WingetUpgrades {
    $map = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $res = Invoke-WingetCommand -Arguments @('upgrade', '--accept-source-agreements')
    $rows = ConvertFrom-WingetTable -Lines $res.Lines
    foreach ($row in $rows) {
        if (-not [string]::IsNullOrWhiteSpace($row.Id) -and -not [string]::IsNullOrWhiteSpace($row.Available)) {
            $map[$row.Id] = $row.Available
        }
    }
    return ,$map
}

function Get-WingetErrorHint {
    param(
        [int]$ExitCode,
        [AllowEmptyString()]
        [string]$Output = ''
    )

    if ($ExitCode -eq 0 -or $ExitCode -eq -1978335189) {
        return ''
    }

    if ($Output -match 'running|in use|close the application') {
        return 'The app may be running. Close it and click Retry Failed.'
    }
    if ($Output -match 'administrator|elevation|access is denied|requires.*admin') {
        return 'Requires Administrator privileges. Try running Resurrect as Admin.'
    }
    if ($Output -match 'hash|checksum') {
        return 'Installer hash mismatch. The upstream package may be updating; try again later.'
    }
    if ($Output -match 'no package found|No applicable installer') {
        return 'No compatible installer found for this Windows architecture.'
    }
    if ($ExitCode -eq -1978335212) {
        return 'Package not found in winget sources.'
    }

    return "Exit code $ExitCode. Expand Logs for details."
}

function ConvertTo-ByteCount {
    param(
        [double]$Value,
        [string]$Unit
    )

    switch ($Unit.ToUpperInvariant()) {
        'B'  { return $Value }
        'KB' { return $Value * 1024 }
        'MB' { return $Value * 1048576 }
        'GB' { return $Value * 1073741824 }
        default { return $Value }
    }
}

function ConvertFrom-WingetProgressLine {
    param(
        [AllowEmptyString()]
        [string]$Line
    )

    if ([string]::IsNullOrWhiteSpace($Line)) {
        return [PSCustomObject]@{ Kind = 'Noise'; Percent = $null; Label = '' }
    }

    $trimmed = $Line.Trim()

    if ($trimmed -match '(\d+(?:\.\d+)?)\s*(B|KB|MB|GB)\s*/\s*(\d+(?:\.\d+)?)\s*(B|KB|MB|GB)') {
        $downloaded = ConvertTo-ByteCount -Value ([double]$Matches[1]) -Unit $Matches[2]
        $total = ConvertTo-ByteCount -Value ([double]$Matches[3]) -Unit $Matches[4]
        $pct = if ($total -gt 0) { [Math]::Min(100, [Math]::Max(0, [int][Math]::Round(($downloaded / $total) * 100))) } else { 0 }
        $label = "$($Matches[1]) $($Matches[2]) / $($Matches[3]) $($Matches[4])"
        return [PSCustomObject]@{ Kind = 'Progress'; Percent = $pct; Label = $label }
    }

    if ($trimmed -match '(?<!\d)(\d{1,3})\s*%') {
        $pct = [Math]::Min(100, [Math]::Max(0, [int]$Matches[1]))
        return [PSCustomObject]@{ Kind = 'Progress'; Percent = $pct; Label = "$pct%" }
    }

    if ($trimmed -match '^[-\\|/\u2580-\u259F\s]+$') {
        return [PSCustomObject]@{ Kind = 'Noise'; Percent = $null; Label = '' }
    }

    return [PSCustomObject]@{ Kind = 'Log'; Percent = $null; Label = $trimmed }
}

function Install-WingetApp {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Id,

        [switch]$Upgrade,

        [scriptblock]$OnOutput
    )

    $verb = if ($Upgrade) { 'upgrade' } else { 'install' }
    $args = @(
        $verb, '--id', $Id, '-e', '--silent',
        '--accept-package-agreements', '--accept-source-agreements'
    )

    if ($OnOutput) {
        $res = Invoke-WingetCommand -Arguments $args -OnLine $OnOutput
    } else {
        $res = Invoke-WingetCommand -Arguments $args
    }

    $outputText = ($res.Lines -join "`r`n").Trim()
    # 0 = installed/upgraded; -1978335189 (0x8A15002B) = already installed and up to date
    $isSuccess = ($res.ExitCode -eq 0) -or ($res.ExitCode -eq -1978335189)
    $hint = if ($isSuccess) { '' } else { Get-WingetErrorHint -ExitCode $res.ExitCode -Output $outputText }
    return [PSCustomObject]@{
        Success  = $isSuccess
        ExitCode = $res.ExitCode
        Output   = $outputText
        Hint     = $hint
    }
}
