$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here

$appStorePath = Join-Path $root 'src\AppStore.ps1'
if (Test-Path $appStorePath) {
    . $appStorePath
}

Describe 'AppStore' {
    It 'returns an empty array when apps.json does not exist' {
        $missingPath = Join-Path $TestDrive 'missing-apps.json'
        $result = Get-AppList -Path $missingPath
        $result.Count | Should Be 0
    }

    It 'returns an empty array when apps.json is empty or whitespace' {
        $emptyPath = Join-Path $TestDrive 'empty-apps.json'
        [System.IO.File]::WriteAllText($emptyPath, "   `r`n", [System.Text.Encoding]::UTF8)
        $result = Get-AppList -Path $emptyPath
        $result.Count | Should Be 0
    }

    It 'saves and loads app entries in a round-trip' {
        $filePath = Join-Path $TestDrive 'apps.json'
        $apps = @(
            [PSCustomObject]@{ id = 'VideoLAN.VLC'; name = 'VLC media player' },
            [PSCustomObject]@{ id = 'Google.AntigravityCLI'; name = 'Antigravity CLI' }
        )

        Save-AppList -Path $filePath -Apps $apps
        $loaded = Get-AppList -Path $filePath

        $loaded.Count | Should Be 2
        $loaded[0].id | Should Be 'VideoLAN.VLC'
        $loaded[0].name | Should Be 'VLC media player'
        $loaded[1].id | Should Be 'Google.AntigravityCLI'
    }

    It 'adds a new app entry and rejects case-insensitive duplicates' {
        $apps = @(
            [PSCustomObject]@{ id = 'VideoLAN.VLC'; name = 'VLC media player' }
        )

        $updated = Add-AppEntry -Apps $apps -Id 'Git.Git' -Name 'Git'
        $updated.Count | Should Be 2
        $updated[1].id | Should Be 'Git.Git'

        { Add-AppEntry -Apps $updated -Id 'videolan.vlc' -Name 'VLC' } | Should Throw
    }

    It 'removes an app entry case-insensitively' {
        $apps = @(
            [PSCustomObject]@{ id = 'VideoLAN.VLC'; name = 'VLC media player' },
            [PSCustomObject]@{ id = 'Git.Git'; name = 'Git' }
        )

        $updated = Remove-AppEntry -Apps $apps -Id 'VIDEOLAN.VLC'
        $updated.Count | Should Be 1
        $updated[0].id | Should Be 'Git.Git'
    }

    It 'backs up malformed apps.json before throwing a descriptive error' {
        $badPath = Join-Path $TestDrive 'bad-apps.json'
        [System.IO.File]::WriteAllText($badPath, '{ not valid json', [System.Text.Encoding]::UTF8)

        { Get-AppList -Path $badPath } | Should Throw

        $backups = Get-ChildItem -Path $TestDrive -Filter 'bad-apps.json.bak.*'
        $backups.Count | Should Be 1
    }
}
