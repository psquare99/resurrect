<#
.SYNOPSIS
    Pure winget CLI wrapper and table parser for Resurrect.
#>

function Invoke-WingetCommand {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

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
        return ,@()
    }

    $sepIndex = -1
    for ($i = 1; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^\s*-{5,}\s*$') {
            $sepIndex = $i
            break
        }
    }

    if ($sepIndex -lt 1) {
        return ,@()
    }

    $headerLine = $Lines[$sepIndex - 1]
    $headerMatches = [regex]::Matches($headerLine, '\S+')
    if ($headerMatches.Count -lt 2) {
        return ,@()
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
    $srcCol = $columns | Where-Object { $_.Name -eq 'Source' } | Select-Object -First 1

    if (-not $nameCol -or -not $idCol) {
        return ,@()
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
        $srcVal = if ($srcCol) { Get-WingetField -Line $line -Start $srcCol.Start -End $srcCol.End } else { '' }

        $results += [PSCustomObject]@{
            Name    = $nameVal
            Id      = $idVal
            Version = $verVal
            Source  = $srcVal
        }
    }

    return ,$results
}

function Search-WingetApps {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Query
    )

    $trimmed = $Query.Trim()
    if ([string]::IsNullOrWhiteSpace($trimmed)) {
        return ,@()
    }

    $res = Invoke-WingetCommand -Arguments @('search', $trimmed, '--accept-source-agreements')
    $rows = ConvertFrom-WingetTable -Lines $res.Lines
    return ,$rows
}

function Get-InstalledWingetIds {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $res = Invoke-WingetCommand -Arguments @('list', '--accept-source-agreements')
    $rows = ConvertFrom-WingetTable -Lines $res.Lines
    foreach ($row in $rows) {
        if (-not [string]::IsNullOrWhiteSpace($row.Id)) {
            [void]$set.Add($row.Id)
        }
    }
    return ,$set
}

function Install-WingetApp {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Id
    )

    $res = Invoke-WingetCommand -Arguments @(
        'install', '--id', $Id, '-e', '--silent',
        '--accept-package-agreements', '--accept-source-agreements'
    )

    $outputText = ($res.Lines -join "`r`n").Trim()
    return [PSCustomObject]@{
        Success  = ($res.ExitCode -eq 0)
        ExitCode = $res.ExitCode
        Output   = $outputText
    }
}
