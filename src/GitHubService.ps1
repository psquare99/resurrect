<#
.SYNOPSIS
    GitHub repository search and automatic Windows release installer for Resurrect.
#>

function Invoke-GitHubApiJson {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Uri
    )

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $headers = @{
        'User-Agent' = 'Resurrect-Windows-Installer'
        'Accept'     = 'application/vnd.github+json'
    }
    return Invoke-RestMethod -Uri $Uri -Headers $headers -Method Get -TimeoutSec 20
}

function Test-GitHubRepoFullName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RepoFullName
    )

    return ($RepoFullName -match '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')
}

function Assert-GitHubRepoFullName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RepoFullName
    )

    if (-not (Test-GitHubRepoFullName -RepoFullName $RepoFullName)) {
        throw "Invalid GitHub repository name '$RepoFullName'. Expected 'owner/repo'."
    }
}

function Get-GitHubTargetArchitecture {
    $arch = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITEW6432')
    if ([string]::IsNullOrWhiteSpace($arch)) {
        $arch = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITECTURE')
    }

    switch ([string]$arch) {
        'ARM64' { return 'arm64' }
        'AMD64' { return 'x64' }
        'X86'   { return 'x86' }
        default  { return 'x64' }
    }
}

function Search-GitHubRepos {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Query
    )

    $trimmed = $Query.Trim()
    if ([string]::IsNullOrWhiteSpace($trimmed)) {
        return @()
    }

    $encoded = [System.Uri]::EscapeDataString($trimmed)
    $uri = "https://api.github.com/search/repositories?q=$encoded&sort=stars&order=desc&per_page=15"
    $res = Invoke-GitHubApiJson -Uri $uri
    if (-not $res -or -not $res.items) {
        return @()
    }

    $mapped = @($res.items | ForEach-Object {
        [PSCustomObject]@{
            Id          = [string]$_.full_name
            Name        = [string]$_.name
            Owner       = [string]$_.owner.login
            Description = if ($_.description) { [string]$_.description } else { '' }
            Stars       = [int]$_.stargazers_count
            Url         = [string]$_.html_url
        }
    })
    return ,$mapped
}

function Select-BestWindowsAsset {
    param(
        [AllowEmptyCollection()]
        [object[]]$Assets = @()
    )

    if (-not $Assets -or $Assets.Count -eq 0) {
        return $null
    }

    $arch = Get-GitHubTargetArchitecture
    $scored = @()

    foreach ($asset in $Assets) {
        $name = [string]$asset.name
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        $lower = $name.ToLowerInvariant()

        # Skip non-Windows / checksum / source archives
        if ($lower -match '\.(dmg|pkg|deb|rpm|appimage|tar\.gz|tar\.xz|tar\.bz2|sha256|sha512|sig|asc|txt|json|blockmap)$') {
            continue
        }
        if ($lower -match '(darwin|macos|osx|linux|ubuntu|debian|freebsd|android|ios)') {
            continue
        }

        $score = 0
        if ($lower -match '\.msi$') { $score += 50 }
        elseif ($lower -match '\.exe$') { $score += 40 }
        elseif ($lower -match '\.zip$') { $score += 30 }
        else { continue }

        if ($lower -match '(win|windows)') { $score += 25 }
        if ($lower -match '(setup|installer)') { $score += 15 }
        if ($lower -match 'portable') { $score += 5 }

        if ($arch -eq 'arm64') {
            if ($lower -match '(arm64|aarch64)') { $score += 30 }
            elseif ($lower -match '(x64|amd64|win64|x86_64)') { $score -= 10 }
            elseif ($lower -match '(x86|win32|386)') { $score -= 30 }
        } elseif ($arch -eq 'x64') {
            if ($lower -match '(x64|amd64|win64|x86_64)') { $score += 20 }
            elseif ($lower -match '(arm64|aarch64)') { $score -= 30 }
            elseif ($lower -match '(x86|win32|386)') { $score -= 5 }
        } else {
            if ($lower -match '(x86|win32|386)') { $score += 20 }
            elseif ($lower -match '(x64|amd64|win64|x86_64)') { $score -= 30 }
        }

        $scored += [PSCustomObject]@{
            Asset = $asset
            Score = $score
        }
    }

    if ($scored.Count -eq 0) {
        return $null
    }

    return ($scored | Sort-Object Score -Descending | Select-Object -First 1).Asset
}

function Get-GitHubLatestWindowsRelease {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RepoFullName
    )

    Assert-GitHubRepoFullName -RepoFullName $RepoFullName
    $uri = "https://api.github.com/repos/$RepoFullName/releases/latest"
    $release = Invoke-GitHubApiJson -Uri $uri
    if (-not $release) {
        return $null
    }

    $best = Select-BestWindowsAsset -Assets @($release.assets)
    if (-not $best) {
        return $null
    }

    return [PSCustomObject]@{
        Tag         = [string]$release.tag_name
        AssetName   = [string]$best.name
        DownloadUrl = [string]$best.browser_download_url
        SizeBytes   = [long]$best.size
    }
}

function Get-GitHubAppInstallDir {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RepoFullName
    )

    Assert-GitHubRepoFullName -RepoFullName $RepoFullName
    $localAppData = [Environment]::GetEnvironmentVariable('LocalAppData')
    if ([string]::IsNullOrWhiteSpace($localAppData)) {
        throw 'LocalAppData is not set; cannot determine the install directory.'
    }
    $safeName = ($RepoFullName -replace '[^a-zA-Z0-9._-]', '_')
    return (Join-Path (Join-Path $localAppData 'Resurrect\Apps') $safeName)
}

function Test-GitHubAppInstalled {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RepoFullName
    )

    $dir = Get-GitHubAppInstallDir -RepoFullName $RepoFullName
    $marker = Join-Path $dir '.resurrect.json'
    return (Test-Path -LiteralPath $marker)
}

function Add-UserPathEntry {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Directory
    )

    $userPath = [System.Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if ($userPath) {
        $parts = @($userPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    }
    $exists = $false
    foreach ($p in $parts) {
        if ($p.Trim().Equals($Directory.Trim(), [System.StringComparison]::OrdinalIgnoreCase)) {
            $exists = $true
            break
        }
    }
    if (-not $exists) {
        $updated = (@($parts) + $Directory.Trim()) -join ';'
        [System.Environment]::SetEnvironmentVariable('Path', $updated, 'User')
    }
}

function Install-GitHubReleaseApp {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RepoFullName,

        [scriptblock]$OnOutput
    )

    $emit = {
        param([string]$msg)
        if ($OnOutput) { & $OnOutput $msg }
    }

    try {
        & $emit "Looking up latest GitHub release for $RepoFullName..."
        $rel = Get-GitHubLatestWindowsRelease -RepoFullName $RepoFullName
        if (-not $rel) {
            return [PSCustomObject]@{
                Success  = $false
                ExitCode = 1
                Output   = "No Windows release asset (.msi, .exe, .zip) found for $RepoFullName."
                Hint     = 'This repository may not publish prebuilt Windows binaries in GitHub Releases.'
            }
        }

        & $emit "Found $($rel.Tag): $($rel.AssetName)"
        $safeAssetName = [System.IO.Path]::GetFileName($rel.AssetName)
        if ([string]::IsNullOrWhiteSpace($safeAssetName)) {
            throw 'The release asset has an invalid file name.'
        }
        $tempFile = Join-Path $env:TEMP ("resurrect_" + [Guid]::NewGuid().ToString('N') + "_" + ($safeAssetName -replace '[^a-zA-Z0-9._-]', '_'))

        & $emit "Downloading $($rel.AssetName)..."
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $rel.DownloadUrl -OutFile $tempFile -UseBasicParsing -TimeoutSec 120

        $appDir = Get-GitHubAppInstallDir -RepoFullName $RepoFullName
        if (-not (Test-Path -LiteralPath $appDir)) {
            New-Item -ItemType Directory -Path $appDir -Force | Out-Null
        }

        $ext = [System.IO.Path]::GetExtension($tempFile).ToLowerInvariant()
        $exitCode = 0

        if ($ext -eq '.msi') {
            & $emit 'Running MSI installer silently...'
            $proc = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/i', "`"$tempFile`"", '/qn', '/norestart') -Wait -PassThru
            $exitCode = $proc.ExitCode
        } elseif ($ext -eq '.zip') {
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $zip = [System.IO.Compression.ZipFile]::OpenRead($tempFile)
            try {
                foreach ($entry in $zip.Entries) {
                    $entryPath = ([string]$entry.FullName).Replace('/', '\')
                    $segments = @($entryPath -split '\\')
                    if ([System.IO.Path]::IsPathRooted($entryPath) -or ($segments -contains '..')) {
                        throw "Unsafe path in archive: $($entry.FullName)"
                    }
                }
            } finally {
                $zip.Dispose()
            }
            & $emit "Extracting archive to $appDir..."
            Expand-Archive -Path $tempFile -DestinationPath $appDir -Force
            Add-UserPathEntry -Directory $appDir
            $nestedDirs = Get-ChildItem -Path $appDir -Directory -ErrorAction SilentlyContinue
            foreach ($nd in $nestedDirs) {
                $hasExe = Get-ChildItem -Path $nd.FullName -Filter '*.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($hasExe) {
                    Add-UserPathEntry -Directory $nd.FullName
                }
            }
            & $emit 'Added extracted tool directory to User PATH.'
        } elseif ($ext -eq '.exe') {
            if ($safeAssetName -match '(?i)(setup|install)') {
                & $emit 'Running installer...'
                $proc = Start-Process -FilePath $tempFile -ArgumentList @('/S') -Wait -PassThru
                $exitCode = $proc.ExitCode
            } else {
                & $emit "Installing portable executable to $appDir..."
                $appDirFull = [System.IO.Path]::GetFullPath($appDir).TrimEnd('\')
                $destExe = [System.IO.Path]::GetFullPath((Join-Path $appDir $safeAssetName))
                if (-not $destExe.StartsWith($appDirFull + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
                    throw 'Release asset path escapes the install directory.'
                }
                Copy-Item -LiteralPath $tempFile -Destination $destExe -Force
                Add-UserPathEntry -Directory $appDir
                & $emit 'Added executable directory to User PATH.'
            }
        }

        Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue

        if ($exitCode -eq 0) {
            $marker = Join-Path $appDir '.resurrect.json'
            $meta = [PSCustomObject]@{
                repo      = $RepoFullName
                tag       = $rel.Tag
                asset     = $rel.AssetName
                installed = (Get-Date).ToString('o')
            } | ConvertTo-Json
            [System.IO.File]::WriteAllText($marker, $meta, [System.Text.UTF8Encoding]::new($false))

            return [PSCustomObject]@{
                Success  = $true
                ExitCode = 0
                Output   = "Installed $RepoFullName ($($rel.Tag))."
                Hint     = ''
            }
        }

        return [PSCustomObject]@{
            Success  = $false
            ExitCode = $exitCode
            Output   = "Installer exited with code $exitCode."
            Hint     = 'The installer may require Administrator privileges or manual confirmation.'
        }
    } catch {
        return [PSCustomObject]@{
            Success  = $false
            ExitCode = 1
            Output   = $_.Exception.Message
            Hint     = 'Download or extraction failed. Check your internet connection or GitHub rate limit.'
        }
    }
}
