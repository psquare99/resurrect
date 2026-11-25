<#
.SYNOPSIS
    Pure JSON persistence helpers for Resurrect's personal app list (apps.json).
#>

function Get-AppList {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return ,@()
    }

    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return ,@()
    }

    try {
        $parsed = $raw | ConvertFrom-Json
    } catch {
        $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $backupPath = "$Path.bak.$timestamp"
        Copy-Item -LiteralPath $Path -Destination $backupPath -Force
        throw "Malformed apps.json at '$Path'. A backup was saved to '$backupPath'. Error: $($_.Exception.Message)"
    }

    if ($null -eq $parsed) {
        return ,@()
    }

    $items = @($parsed | Where-Object { $_ -and $_.id } | ForEach-Object {
        [PSCustomObject]@{
            id   = [string]$_.id
            name = if ($_.name) { [string]$_.name } else { [string]$_.id }
        }
    })

    return ,$items
}

function Save-AppList {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [AllowEmptyCollection()]
        [object[]]$Apps = @()
    )

    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    $normalized = @($Apps | ForEach-Object {
        [PSCustomObject]@{
            id   = [string]$_.id
            name = [string]$_.name
        }
    })

    $json = if ($normalized.Count -eq 0) {
        '[]'
    } else {
        ConvertTo-Json -InputObject $normalized -Depth 4
    }

    [System.IO.File]::WriteAllText($Path, $json, [System.Text.UTF8Encoding]::new($false))
}

function Add-AppEntry {
    param(
        [AllowEmptyCollection()]
        [object[]]$Apps = @(),

        [Parameter(Mandatory = $true)]
        [string]$Id,

        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    $trimmedId = $Id.Trim()
    $trimmedName = $Name.Trim()

    if ([string]::IsNullOrWhiteSpace($trimmedId)) {
        throw 'App ID cannot be empty.'
    }
    if ([string]::IsNullOrWhiteSpace($trimmedName)) {
        $trimmedName = $trimmedId
    }

    foreach ($existing in $Apps) {
        if ($existing.id -and $existing.id.Equals($trimmedId, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "App '$trimmedId' is already in your list."
        }
    }

    $result = @($Apps) + [PSCustomObject]@{
        id   = $trimmedId
        name = $trimmedName
    }

    return ,$result
}

function Remove-AppEntry {
    param(
        [AllowEmptyCollection()]
        [object[]]$Apps = @(),

        [Parameter(Mandatory = $true)]
        [string]$Id
    )

    $trimmedId = $Id.Trim()
    $result = @($Apps | Where-Object {
        -not ($_.id -and $_.id.Equals($trimmedId, [System.StringComparison]::OrdinalIgnoreCase))
    })

    return ,$result
}
