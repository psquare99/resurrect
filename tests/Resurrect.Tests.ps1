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

$catalogPath = Join-Path $root 'src\Catalog.ps1'
if (Test-Path $catalogPath) {
    . $catalogPath
}

$scriptServicePath = Join-Path $root 'src\ScriptService.ps1'
if (Test-Path $scriptServicePath) {
    . $scriptServicePath
}

$githubServicePath = Join-Path $root 'src\GitHubService.ps1'
if (Test-Path $githubServicePath) {
    . $githubServicePath
}

$webServerPath = Join-Path $root 'src\WebServer.ps1'
if (Test-Path $webServerPath) {
    . $webServerPath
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

    It 'parses winget upgrade table and returns available versions' {
        Mock Invoke-WingetCommand {
            [PSCustomObject]@{
                ExitCode = 0
                Lines    = @(
                    'Name             Id            Version Available Source',
                    '-------------------------------------------------------',
                    'Git              Git.Git       2.45.0  2.47.0    winget'
                )
            }
        }

        $upgrades = Get-WingetUpgrades
        $upgrades.ContainsKey('git.git') | Should Be $true
        $upgrades['Git.Git'] | Should Be '2.47.0'
    }

    It 'maps common winget failure outputs to actionable hints' {
        (Get-WingetErrorHint -ExitCode 1 -Output 'Application is currently running') | Should Match 'running'
        (Get-WingetErrorHint -ExitCode 1 -Output 'Requires administrator elevation') | Should Match 'Administrator'
        (Get-WingetErrorHint -ExitCode -1978335212 -Output '') | Should Match 'not found'
    }
}

Describe 'AppStore Merging & Categories' {
    It 'merges incoming apps without duplicating existing IDs case-insensitively' {
        $existing = @(
            [PSCustomObject]@{ id = 'Git.Git'; name = 'Git'; category = 'CLI & Runtimes'; type = 'winget' }
        )
        $incoming = @(
            [PSCustomObject]@{ id = 'git.git'; name = 'Git'; category = 'Dev Tools' },
            [PSCustomObject]@{ id = '7zip.7zip'; name = '7-Zip'; category = 'Utilities' }
        )

        $res = Merge-AppEntries -Existing $existing -Incoming $incoming
        $res.Added | Should Be 1
        $res.Skipped | Should Be 1
        $res.Apps.Count | Should Be 2
        $res.Apps[1].category | Should Be 'Utilities'
    }
}

Describe 'Catalog & WebServer' {
    It 'provides curated starter packs with valid app entries' {
        $packs = Get-CuratedCatalog
        $packs.Count | Should BeGreaterThan 0
        $packs[0].apps.Count | Should BeGreaterThan 0
        $packs[0].apps[0].id | Should Not BeNullOrEmpty
    }

    It 'allocates a valid free localhost TCP port' {
        $port = Get-FreeTcpPort
        $port | Should BeGreaterThan 1024
    }
}

Describe 'ScriptService & CLI Apps' {
    It 'round-trips script/npm/pip app fields in AppStore' {
        $filePath = Join-Path $TestDrive 'cli-apps.json'
        $apps = @(
            [PSCustomObject]@{
                id             = 'uv-cli'
                name           = 'uv'
                category       = 'CLI & Runtimes'
                type           = 'script'
                installCommand = 'irm https://astral.sh/uv/install.ps1 | iex'
                checkCommand   = 'uv --version'
            }
        )

        Save-AppList -Path $filePath -Apps $apps
        $loaded = Get-AppList -Path $filePath

        $loaded.Count | Should Be 1
        $loaded[0].type | Should Be 'script'
        $loaded[0].installCommand | Should Be 'irm https://astral.sh/uv/install.ps1 | iex'
        $loaded[0].checkCommand | Should Be 'uv --version'
    }

    It 'resolves install and check commands for npm, pip, and script types' {
        (Resolve-AppInstallCommand -Type 'npm' -Id 'pnpm') | Should Be 'npm install -g pnpm'
        (Resolve-AppInstallCommand -Type 'pip' -Id 'ruff') | Should Be 'python -m pip install --upgrade ruff'
        (Resolve-AppInstallCommand -Type 'script' -Id 'uv' -InstallCommand 'irm x | iex') | Should Be 'irm x | iex'

        (Resolve-AppCheckCommand -Type 'npm' -Id 'pnpm') | Should Be 'npm list -g pnpm --depth=0'
        (Resolve-AppCheckCommand -Type 'pip' -Id 'ruff') | Should Be 'python -m pip show ruff'
        (Resolve-AppCheckCommand -Type 'script' -Id 'uv' -CheckCommand 'uv --version') | Should Be 'uv --version'
    }

    It 'detects installed status and runs custom PowerShell snippets' {
        (Test-CustomAppInstalled -Type 'script' -Id 'ps-check' -CheckCommand 'exit 0') | Should Be $true
        (Test-CustomAppInstalled -Type 'script' -Id 'ps-check' -CheckCommand 'exit 1') | Should Be $false

        $res = Install-CustomApp -Type 'script' -Id 'echo-test' -InstallCommand 'Write-Output "ok"'
        $res.Success | Should Be $true
        $res.Output | Should Match 'ok'
    }
}

Describe 'GitHubService' {
    It 'selects the best Windows x64 installer asset and ignores macOS/Linux/checksums' {
        $assets = @(
            [PSCustomObject]@{ name = 'myapp-linux-amd64.tar.gz'; browser_download_url = 'https://example.com/1'; size = 100 },
            [PSCustomObject]@{ name = 'myapp-darwin-arm64.dmg'; browser_download_url = 'https://example.com/2'; size = 100 },
            [PSCustomObject]@{ name = 'myapp-win-x64.zip'; browser_download_url = 'https://example.com/3'; size = 100 },
            [PSCustomObject]@{ name = 'myapp-win-x64-setup.exe'; browser_download_url = 'https://example.com/4'; size = 100 },
            [PSCustomObject]@{ name = 'myapp-win-x64.msi.sha256'; browser_download_url = 'https://example.com/5'; size = 100 }
        )

        $best = Select-BestWindowsAsset -Assets $assets
        $best | Should Not BeNullOrEmpty
        $best.name | Should Be 'myapp-win-x64-setup.exe'
    }

    It 'returns null when no Windows-compatible release asset exists' {
        $assets = @(
            [PSCustomObject]@{ name = 'tool-linux.AppImage'; browser_download_url = 'https://example.com/1'; size = 100 },
            [PSCustomObject]@{ name = 'tool-macos.dmg'; browser_download_url = 'https://example.com/2'; size = 100 }
        )

        $best = Select-BestWindowsAsset -Assets $assets
        $best | Should BeNullOrEmpty
    }

    It 'maps GitHub repository search results cleanly' {
        Mock Invoke-GitHubApiJson {
            [PSCustomObject]@{
                items = @(
                    [PSCustomObject]@{
                        full_name       = 'localsend/localsend'
                        name            = 'localsend'
                        owner           = [PSCustomObject]@{ login = 'localsend' }
                        description     = 'An open-source cross-platform alternative to AirDrop'
                        stargazers_count = 52000
                        html_url        = 'https://github.com/localsend/localsend'
                    }
                )
            }
        }

        $repos = Search-GitHubRepos -Query 'localsend'
        $repos.Count | Should Be 1
        $repos[0].Id | Should Be 'localsend/localsend'
        $repos[0].Stars | Should Be 52000
    }
}

Describe 'WebServer security, state helpers, and persistence' {
    It 'requires a valid session token and matching host/origin for API requests' {
        $state = @{ SessionToken = 'secret-token' }
        $headers = @{
            'X-Resurrect-Token' = 'secret-token'
            'Host'              = '127.0.0.1:8080'
            'Origin'            = 'http://127.0.0.1:8080'
            'Sec-Fetch-Site'    = 'same-origin'
        }
        $request = [PSCustomObject]@{ Headers = $headers }

        Test-ResurrectRequestAuthorized -Request $request -State $state -Port 8080 | Should Be $true

        $headers['X-Resurrect-Token'] = 'wrong'
        Test-ResurrectRequestAuthorized -Request $request -State $state -Port 8080 | Should Be $false

        $headers['X-Resurrect-Token'] = 'secret-token'
        $headers['Origin'] = 'https://evil.example'
        Test-ResurrectRequestAuthorized -Request $request -State $state -Port 8080 | Should Be $false

        $headers['Origin'] = 'http://127.0.0.1:8080'
        $headers['Host'] = 'evil.example'
        Test-ResurrectRequestAuthorized -Request $request -State $state -Port 8080 | Should Be $false
    }

    It 'rejects non-JSON and oversized request bodies' {
        $jsonBytes = [System.Text.Encoding]::UTF8.GetBytes('{}')
        $request = [PSCustomObject]@{
            HasEntityBody   = $true
            ContentType     = 'text/plain'
            ContentLength64 = $jsonBytes.Length
            InputStream     = (New-Object System.IO.MemoryStream($jsonBytes))
        }
        { Read-JsonBody -Request $request } | Should Throw

        $request.ContentType = 'application/json'
        $request.ContentLength64 = 2097152
        { Read-JsonBody -Request $request } | Should Throw
    }

    It 'clamps an overflowing since value when reading logs' {
        $logs = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        [void]$logs.Add('[00:00:01] first')
        [void]$logs.Add('[00:00:02] second')
        $page = Get-LogPage -State @{ Logs = $logs } -Since '999999999999999999999999'

        $page.Total | Should Be 2
        @($page.Logs).Count | Should Be 0
    }

    It 'treats UpdateAvailable items as upgrades and leaves Ready items as installs' {
        $update = [PSCustomObject]@{ originalStatus = 'UpdateAvailable' }
        $ready = [PSCustomObject]@{ originalStatus = 'Ready' }

        (Test-InstallBatchUpgrade -Item $update -Mode 'install') | Should Be $true
        (Test-InstallBatchUpgrade -Item $ready -Mode 'install') | Should Be $false
        (Test-InstallBatchUpgrade -Item $ready -Mode 'upgrade') | Should Be $true
    }

    It 'keeps every loaded app distinct when synchronizing state' {
        $filePath = Join-Path $TestDrive 'sync-apps.json'
        Save-AppList -Path $filePath -Apps @(
            [PSCustomObject]@{ id = 'VideoLAN.VLC'; name = 'VLC' },
            [PSCustomObject]@{ id = 'Git.Git'; name = 'Git' }
        )

        $state = @{
            AppItems = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        }
        Sync-AppListState -State $state -AppsJsonPath $filePath

        @($state.AppItems).Count | Should Be 2
        (@($state.AppItems | ForEach-Object { $_.id }) -contains 'Git.Git') | Should Be $true
    }

    It 'preserves live app objects while synchronizing state' {
        $filePath = Join-Path $TestDrive 'sync-live-apps.json'
        Save-AppList -Path $filePath -Apps @([PSCustomObject]@{ id = 'Git.Git'; name = 'Git' })

        $live = [hashtable]::Synchronized(@{
            id               = 'Git.Git'
            name             = 'Old name'
            category         = 'General'
            type             = 'winget'
            installCommand   = ''
            checkCommand     = ''
            status           = 'Installing'
            availableVersion = ''
            errorHint        = ''
        })
        $state = @{
            AppItems = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        }
        [void]$state.AppItems.Add($live)

        Sync-AppListState -State $state -AppsJsonPath $filePath

        [object]::ReferenceEquals($state.AppItems[0], $live) | Should Be $true
        $state.AppItems[0].name | Should Be 'Git'
        $state.AppItems[0].status | Should Be 'Installing'
    }

    It 'includes custom command fields in the state payload for export fidelity' {
        $items = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        [void]$items.Add([hashtable]::Synchronized(@{
            id               = 'uv-cli'
            name             = 'uv'
            category         = 'CLI & Runtimes'
            type             = 'script'
            installCommand   = 'irm https://astral.sh/uv/install.ps1 | iex'
            checkCommand     = 'uv --version'
            status           = 'Ready'
            availableVersion = ''
            errorHint        = ''
        }))

        $payload = @(Get-AppStatePayload -State @{ AppItems = $items })
        $payload.Count | Should Be 1
        $payload[0].installCommand | Should Be 'irm https://astral.sh/uv/install.ps1 | iex'
        $payload[0].checkCommand | Should Be 'uv --version'
    }

    It 'writes apps.json atomically without leaving temp files' {
        $filePath = Join-Path $TestDrive 'atomic-apps.json'
        Save-AppList -Path $filePath -Apps @([PSCustomObject]@{ id = 'Git.Git'; name = 'Git' })

        @(Get-ChildItem -Path $TestDrive -Filter 'atomic-apps.json.tmp.*').Count | Should Be 0
        @(Get-ChildItem -Path $TestDrive -Filter 'atomic-apps.json.replace-bak.*').Count | Should Be 0
        @(Get-AppList -Path $filePath).Count | Should Be 1
    }
}

Describe 'Input validation' {
    It 'rejects unsupported app types when adding entries' {
        { Add-AppEntry -Apps @() -Id 'bad.type' -Name 'Bad' -Type 'foo' } | Should Throw
    }

    It 'rejects shell metacharacters in npm and pip package IDs' {
        (Test-PackageIdForType -Type 'npm' -Id '@scope/pkg') | Should Be $true
        (Test-PackageIdForType -Type 'npm' -Id 'pkg; calc.exe') | Should Be $false
        (Test-PackageIdForType -Type 'pip' -Id 'ruff') | Should Be $true
        (Test-PackageIdForType -Type 'pip' -Id 'ruff & calc') | Should Be $false
        { Assert-PackageIdForType -Type 'pip' -Id 'ruff; calc' } | Should Throw
    }

    It 'rejects GitHub owner/repo names containing path separators' {
        (Test-GitHubRepoFullName -RepoFullName 'owner/repo') | Should Be $true
        (Test-GitHubRepoFullName -RepoFullName 'owner/repo/../../evil') | Should Be $false
        { Assert-GitHubRepoFullName -RepoFullName 'owner/repo?x=1' } | Should Throw
    }
}
