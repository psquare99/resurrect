$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here

$appStorePath = Join-Path $root 'src\AppStore.ps1'
if (Test-Path $appStorePath) {
    . $appStorePath
}

$wingetServicePath = Join-Path $root 'src\WingetService.ps1'
if (Test-Path $wingetServicePath) {
    . $wingetServicePath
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


Describe 'WingetService' {
    It 'parses winget search output with spinner noise and Match/Source columns' {
        $lines = @(
            '   - ',
            '   \ ',
            'Name                   Id                    Version Match          Source',
            '--------------------------------------------------------------------------',
            'VLC media player       VideoLAN.VLC          3.0.21                 winget',
            'Antigravity CLI        Google.AntigravityCLI 1.5.16  Tag: cli       winget'
        )

        $rows = ConvertFrom-WingetTable -Lines $lines
        $rows.Count | Should Be 2
        $rows[0].Name | Should Be 'VLC media player'
        $rows[0].Id | Should Be 'VideoLAN.VLC'
        $rows[0].Version | Should Be '3.0.21'
        $rows[0].Source | Should Be 'winget'
        $rows[1].Name | Should Be 'Antigravity CLI'
        $rows[1].Id | Should Be 'Google.AntigravityCLI'
        $rows[1].Version | Should Be '1.5.16'
    }

    It 'parses winget list output when trailing columns are omitted on short lines' {
        $lines = @(
            'Name            Id               Version   Available Source',
            '-----------------------------------------------------------',
            'Git             Git.Git          2.47.0',
            'Visual Studio   Microsoft.VSCode 1.95.0    1.96.0    winget'
        )

        $rows = ConvertFrom-WingetTable -Lines $lines
        $rows.Count | Should Be 2
        $rows[0].Id | Should Be 'Git.Git'
        $rows[0].Version | Should Be '2.47.0'
        $rows[0].Source | Should Be ''
        $rows[1].Id | Should Be 'Microsoft.VSCode'
        $rows[1].Source | Should Be 'winget'
    }

    It 'returns empty array when no table separator is present' {
        $lines = @(
            'No package found matching input criteria.'
        )

        $rows = ConvertFrom-WingetTable -Lines $lines
        $rows.Count | Should Be 0
    }

    It 'returns Success = $true when Install-WingetApp exits with 0' {
        Mock Invoke-WingetCommand {
            [PSCustomObject]@{
                ExitCode = 0
                Lines    = @('Successfully installed')
            }
        }

        $res = Install-WingetApp -Id 'VideoLAN.VLC'
        $res.Success | Should Be $true
        $res.ExitCode | Should Be 0
        $res.Output | Should Match 'Successfully installed'
    }

    It 'returns Success = $true when Install-WingetApp reports already up to date (-1978335189)' {
        Mock Invoke-WingetCommand {
            [PSCustomObject]@{
                ExitCode = -1978335189
                Lines    = @('Found an existing package already installed.', 'No newer package versions are available from the configured sources.')
            }
        }

        $res = Install-WingetApp -Id 'VideoLAN.VLC'
        $res.Success | Should Be $true
        $res.ExitCode | Should Be -1978335189
    }

    It 'returns Success = $false with ExitCode when Install-WingetApp fails' {
        Mock Invoke-WingetCommand {
            [PSCustomObject]@{
                ExitCode = -1978335212
                Lines    = @('Installer failed with exit code 1603')
            }
        }

        $res = Install-WingetApp -Id 'Broken.App'
        $res.Success | Should Be $false
        $res.ExitCode | Should Be -1978335212
        $res.Output | Should Match '1603'
    }

    It 'returns case-insensitive HashSet from Get-InstalledWingetIds' {
        Mock Invoke-WingetCommand {
            [PSCustomObject]@{
                ExitCode = 0
                Lines    = @(
                    'Name             Id            Version Source',
                    '---------------------------------------------',
                    'VLC media player VideoLAN.VLC  3.0.21  winget'
                )
            }
        }

        $ids = Get-InstalledWingetIds
        $ids.Contains('videolan.vlc') | Should Be $true
        $ids.Contains('Git.Git') | Should Be $false
    }

    It 'parses MB/MB download progress lines into percentage and label' {
        $p = ConvertFrom-WingetProgressLine -Line '  ████████████░░░░░░░░  25.0 MB / 50.0 MB'
        $p.Kind | Should Be 'Progress'
        $p.Percent | Should Be 50
        $p.Label | Should Be '25.0 MB / 50.0 MB'
    }

    It 'parses KB/MB mixed units into accurate percentage' {
        $p = ConvertFrom-WingetProgressLine -Line '  512 KB / 2.0 MB'
        $p.Kind | Should Be 'Progress'
        $p.Percent | Should Be 25
    }

    It 'parses percentage-only progress lines' {
        $p = ConvertFrom-WingetProgressLine -Line '  73% '
        $p.Kind | Should Be 'Progress'
        $p.Percent | Should Be 73
    }

    It 'filters spinner-only noise and keeps status lines' {
        (ConvertFrom-WingetProgressLine -Line '   \ ').Kind | Should Be 'Noise'
        $s = ConvertFrom-WingetProgressLine -Line 'Downloading https://get.videolan.org/vlc.exe'
        $s.Kind | Should Be 'Log'
        $s.Label | Should Be 'Downloading https://get.videolan.org/vlc.exe'
    }
}
