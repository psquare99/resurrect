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
            id             = [string]$_.id
            name           = if ($_.name) { [string]$_.name } else { [string]$_.id }
            category       = if ($_.PSObject.Properties['category'] -and $_.category) { [string]$_.category } else { 'General' }
            type           = if ($_.PSObject.Properties['type'] -and $_.type) { [string]$_.type } else { 'winget' }
            installCommand = if ($_.PSObject.Properties['installCommand'] -and $_.installCommand) { [string]$_.installCommand } else { '' }
            checkCommand   = if ($_.PSObject.Properties['checkCommand'] -and $_.checkCommand) { [string]$_.checkCommand } else { '' }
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
        $obj = [ordered]@{
            id   = [string]$_.id
            name = [string]$_.name
        }
        if ($_.PSObject.Properties['category'] -and -not [string]::IsNullOrWhiteSpace($_.category) -and $_.category -ne 'General') {
            $obj['category'] = [string]$_.category
        }
        if ($_.PSObject.Properties['type'] -and -not [string]::IsNullOrWhiteSpace($_.type) -and $_.type -ne 'winget') {
            $obj['type'] = [string]$_.type
        }
        if ($_.PSObject.Properties['installCommand'] -and -not [string]::IsNullOrWhiteSpace($_.installCommand)) {
            $obj['installCommand'] = [string]$_.installCommand
        }
        if ($_.PSObject.Properties['checkCommand'] -and -not [string]::IsNullOrWhiteSpace($_.checkCommand)) {
            $obj['checkCommand'] = [string]$_.checkCommand
        }
        [PSCustomObject]$obj
    })

    $json = if ($normalized.Count -eq 0) {
        '[]'
    } else {
        ConvertTo-Json -InputObject $normalized -Depth 4
    }

    $unique = [Guid]::NewGuid().ToString('N')
    $tempPath = "$Path.tmp.$unique"
    $backupPath = "$Path.replace-bak.$unique"
    [System.IO.File]::WriteAllText($tempPath, $json, [System.Text.UTF8Encoding]::new($false))
    try {
        if (Test-Path -LiteralPath $Path) {
            [System.IO.File]::Replace($tempPath, $Path, $backupPath)
            Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue
        } else {
            [System.IO.File]::Move($tempPath, $Path)
        }
    } catch {
        Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue
        throw
    }
}

function Add-AppEntry {
    param(
        [AllowEmptyCollection()]
        [object[]]$Apps = @(),

        [Parameter(Mandatory = $true)]
        [string]$Id,

        [Parameter(Mandatory = $true)]
        [string]$Name,

        [string]$Category = 'General',

        [string]$Type = 'winget',

        [string]$InstallCommand = '',

        [string]$CheckCommand = ''
    )

    $trimmedId = $Id.Trim()
    $trimmedName = $Name.Trim()
    $trimmedCategory = if ([string]::IsNullOrWhiteSpace($Category)) { 'General' } else { $Category.Trim() }
    $trimmedType = if ([string]::IsNullOrWhiteSpace($Type)) { 'winget' } else { $Type.Trim().ToLowerInvariant() }
    $trimmedInstall = if ([string]::IsNullOrWhiteSpace($InstallCommand)) { '' } else { $InstallCommand.Trim() }
    $trimmedCheck = if ([string]::IsNullOrWhiteSpace($CheckCommand)) { '' } else { $CheckCommand.Trim() }

    if ([string]::IsNullOrWhiteSpace($trimmedId)) {
        throw 'App ID cannot be empty.'
    }
    if ([string]::IsNullOrWhiteSpace($trimmedName)) {
        $trimmedName = $trimmedId
    }

    $allowedTypes = @('winget', 'npm', 'pip', 'script', 'github')
    if ($allowedTypes -notcontains $trimmedType) {
        throw "Unsupported app type '$trimmedType'."
    }

    foreach ($existing in $Apps) {
        if ($existing.id -and $existing.id.Equals($trimmedId, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "App '$trimmedId' is already in your list."
        }
    }

    $result = @($Apps) + [PSCustomObject]@{
        id             = $trimmedId
        name           = $trimmedName
        category       = $trimmedCategory
        type           = $trimmedType
        installCommand = $trimmedInstall
        checkCommand   = $trimmedCheck
    }

    return ,$result
}

function Merge-AppEntries {
    param(
        [AllowEmptyCollection()]
        [object[]]$Existing = @(),

        [AllowEmptyCollection()]
        [object[]]$Incoming = @()
    )

    $current = @($Existing)
    $added = 0
    $skipped = 0

    foreach ($item in $Incoming) {
        if (-not $item -or [string]::IsNullOrWhiteSpace($item.id)) {
            continue
        }
        $cat = if ($item.PSObject.Properties['category'] -and $item.category) { [string]$item.category } else { 'General' }
        $typ = if ($item.PSObject.Properties['type'] -and $item.type) { [string]$item.type } else { 'winget' }
        $nm = if ($item.PSObject.Properties['name'] -and $item.name) { [string]$item.name } else { [string]$item.id }
        $inst = if ($item.PSObject.Properties['installCommand'] -and $item.installCommand) { [string]$item.installCommand } else { '' }
        $chk = if ($item.PSObject.Properties['checkCommand'] -and $item.checkCommand) { [string]$item.checkCommand } else { '' }

        try {
            $current = Add-AppEntry -Apps $current -Id ([string]$item.id) -Name $nm -Category $cat -Type $typ -InstallCommand $inst -CheckCommand $chk
            $added++
        } catch {
            $message = $_.Exception.Message
            if ($message -match 'already in your list|cannot be empty|Unsupported app type') {
                $skipped++
            } else {
                throw
            }
        }
    }

    return [PSCustomObject]@{
        Apps    = $current
        Added   = $added
        Skipped = $skipped
    }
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
