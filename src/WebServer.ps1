<#
.SYNOPSIS
    Local HTTP server and Microsoft Edge --app launcher for Resurrect.
#>

function Get-FreeTcpPort {
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    try {
        $listener.Start()
        return $listener.LocalEndpoint.Port
    } finally {
        $listener.Stop()
    }
}

function New-ResurrectSessionToken {
    return [Guid]::NewGuid().ToString('N')
}

function Start-HttpListenerOnLoopback {
    param([int]$Port = 0)

    $maxAttempts = if ($Port -gt 0) { 1 } else { 8 }
    for ($attempt = 0; $attempt -lt $maxAttempts; $attempt++) {
        $candidate = if ($Port -gt 0) { $Port } else { Get-FreeTcpPort }
        $listener = New-Object System.Net.HttpListener
        try {
            $listener.Prefixes.Add("http://127.0.0.1:$candidate/")
            $listener.Start()
            return [PSCustomObject]@{ Listener = $listener; Port = $candidate }
        } catch {
            try { $listener.Close() } catch {}
            if ($Port -gt 0 -or $attempt -eq ($maxAttempts - 1)) {
                throw
            }
        }
    }

    throw 'Could not allocate a free loopback port.'
}

function Find-EdgeExecutable {
    $candidates = @()
    foreach ($name in @('ProgramFiles(x86)', 'ProgramFiles', 'LocalAppData')) {
        $base = [Environment]::GetEnvironmentVariable($name)
        if (-not [string]::IsNullOrWhiteSpace($base)) {
            $candidates += (Join-Path $base 'Microsoft\Edge\Application\msedge.exe')
        }
    }
    foreach ($path in $candidates) {
        if ($path -and (Test-Path -LiteralPath $path)) {
            return $path
        }
    }
    return $null
}

function Send-HttpResponse {
    param(
        [Parameter(Mandatory = $true)]
        $Response,
        [int]$StatusCode = 200,
        [string]$ContentType = 'application/json; charset=utf-8',
        [byte[]]$Bytes
    )

    $Response.StatusCode = $StatusCode
    $Response.ContentType = $ContentType
    foreach ($header in @(
        @{ Name = 'Cache-Control'; Value = 'no-store' },
        @{ Name = 'X-Content-Type-Options'; Value = 'nosniff' },
        @{ Name = 'Referrer-Policy'; Value = 'no-referrer' }
    )) {
        try { $Response.Headers.Add($header.Name, $header.Value) } catch {}
    }
    if ($null -eq $Bytes) {
        $Bytes = [byte[]]@()
    }
    $Response.ContentLength64 = $Bytes.Length
    try {
        $Response.OutputStream.Write($Bytes, 0, $Bytes.Length)
    } catch {
        # Client disconnected mid-write; safe to ignore
    } finally {
        try { $Response.OutputStream.Close() } catch {}
    }
}

function Send-JsonResponse {
    param(
        [Parameter(Mandatory = $true)]
        $Response,
        [int]$StatusCode = 200,
        $Data
    )

    $json = ConvertTo-Json -InputObject $Data -Depth 8
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    Send-HttpResponse -Response $Response -StatusCode $StatusCode -ContentType 'application/json; charset=utf-8' -Bytes $bytes
}

function Read-JsonBody {
    param($Request)

    if (-not $Request.HasEntityBody) {
        return $null
    }

    $contentType = [string]$Request.ContentType
    if ($contentType -notmatch 'application/json') {
        throw 'Content-Type must be application/json.'
    }

    $limit = 1048576
    $contentLength = [long]$Request.ContentLength64
    if ($contentLength -gt $limit) {
        throw 'Request body is too large.'
    }

    $reader = New-Object System.IO.StreamReader($Request.InputStream, [System.Text.Encoding]::UTF8)
    try {
        $buffer = New-Object char[] ($limit + 1)
        $read = $reader.Read($buffer, 0, $buffer.Length)
        if ($read -gt $limit) {
            throw 'Request body is too large.'
        }
        if ($read -le 0) {
            return $null
        }
        $raw = [string]::new($buffer, 0, $read)
    } finally {
        $reader.Close()
    }

    if ([string]::IsNullOrWhiteSpace($raw)) {
        return $null
    }

    try {
        return ($raw | ConvertFrom-Json)
    } catch {
        throw 'Invalid JSON body.'
    }
}

function Add-ServerLog {
    param(
        $State,
        [string]$Message
    )
    $ts = Get-Date -Format 'HH:mm:ss'
    [void]$State.Logs.Add("[$ts] $Message")
}

function Test-ResurrectRequestAuthorized {
    param(
        $Request,
        $State,
        [int]$Port
    )

    $token = [string]$Request.Headers['X-Resurrect-Token']
    if ([string]::IsNullOrWhiteSpace($token) -or $token -ne [string]$State.SessionToken) {
        return $false
    }

    $hostHeader = [string]$Request.Headers['Host']
    if (-not [string]::IsNullOrWhiteSpace($hostHeader)) {
        $expectedHosts = @("127.0.0.1:$Port", "localhost:$Port")
        $matchesHost = $false
        foreach ($expected in $expectedHosts) {
            if ($hostHeader.Equals($expected, [System.StringComparison]::OrdinalIgnoreCase)) {
                $matchesHost = $true
                break
            }
        }
        if (-not $matchesHost) { return $false }
    }

    $origin = [string]$Request.Headers['Origin']
    if (-not [string]::IsNullOrWhiteSpace($origin)) {
        $allowedOrigins = @("http://127.0.0.1:$Port", "http://localhost:$Port")
        if ($allowedOrigins -notcontains $origin.TrimEnd('/')) {
            return $false
        }
    }

    $fetchSite = [string]$Request.Headers['Sec-Fetch-Site']
    if (-not [string]::IsNullOrWhiteSpace($fetchSite) -and $fetchSite -notin @('none', 'same-origin')) {
        return $false
    }

    return $true
}

function Update-ResurrectActivity {
    param($State)
    $State.LastPingUtc = [DateTime]::UtcNow
}

function Try-BeginOperation {
    param(
        $State,
        [string]$Name
    )

    $lock = $State.SyncRoot
    [System.Threading.Monitor]::Enter($lock)
    try {
        if ($State[$Name]) { return $false }
        $State[$Name] = $true
        return $true
    } finally {
        [System.Threading.Monitor]::Exit($lock)
    }
}

function Add-BackgroundJob {
    param(
        $State,
        $PowerShell,
        $Handle,
        [string]$Name = 'background task'
    )

    [void]$State.BackgroundJobs.Add([PSCustomObject]@{
        PowerShell = $PowerShell
        Handle     = $Handle
        Name       = $Name
    })
}

function Start-TrackedBackgroundScript {
    param(
        $State,
        [scriptblock]$Script,
        [object[]]$Arguments = @(),
        [string]$Name = 'background task',
        [string]$ResetFlag = ''
    )

    $ps = $null
    try {
        $ps = [PowerShell]::Create()
        [void]$ps.AddScript($Script)
        foreach ($arg in $Arguments) {
            [void]$ps.AddArgument($arg)
        }
        $handle = $ps.BeginInvoke()
        Add-BackgroundJob -State $State -PowerShell $ps -Handle $handle -Name $Name
        return $true
    } catch {
        Add-ServerLog -State $State -Message "Could not start $Name : $($_.Exception.Message)"
        if ($ResetFlag) { $State[$ResetFlag] = $false }
        if ($ps) {
            try { $ps.Dispose() } catch {}
        }
        return $false
    }
}

function Complete-BackgroundJobs {
    param($State)

    $completed = @()
    foreach ($job in @($State.BackgroundJobs)) {
        if (-not $job.Handle.IsCompleted) { continue }
        try {
            $null = $job.PowerShell.EndInvoke($job.Handle)
            if ($job.PowerShell.HadErrors -and $job.PowerShell.Streams.Error.Count -gt 0) {
                $detail = ($job.PowerShell.Streams.Error | ForEach-Object { $_.ToString() }) -join ' | '
                Add-ServerLog -State $State -Message "$($job.Name) reported errors: $detail"
            }
        } catch {
            Add-ServerLog -State $State -Message "$($job.Name) failed: $($_.Exception.Message)"
        } finally {
            try { $job.PowerShell.Dispose() } catch {}
            $completed += $job
        }
    }

    foreach ($job in $completed) {
        [void]$State.BackgroundJobs.Remove($job)
    }
}

function Get-LogPage {
    param(
        $State,
        [string]$Since = ''
    )

    $allLogs = @($State.Logs)
    $parsed = [long]0
    $start = 0
    $sinceText = [string]$Since
    if ([long]::TryParse($sinceText, [ref]$parsed)) {
        if ($parsed -gt 0) {
            $start = [int][Math]::Min($parsed, $allLogs.Count)
        }
    } elseif (-not [string]::IsNullOrWhiteSpace($sinceText)) {
        # Overflowing numeric values should return no logs, not everything.
        $start = $allLogs.Count
    }

    $logs = @()
    if ($allLogs.Count -gt 0 -and $start -lt $allLogs.Count) {
        $logs = @($allLogs[$start..($allLogs.Count - 1)])
    }

    return [PSCustomObject]@{ Logs = $logs; Total = $allLogs.Count }
}

function Get-AppStatePayload {
    param($State)

    return @($State.AppItems | ForEach-Object {
        @{
            id               = $_.id
            name             = $_.name
            category         = $_.category
            type             = $_.type
            installCommand   = $_.installCommand
            checkCommand     = $_.checkCommand
            status           = $_.status
            availableVersion = $_.availableVersion
            errorHint        = $_.errorHint
        }
    })
}

function Test-InstallBatchUpgrade {
    param(
        $Item,
        [string]$Mode
    )

    if ($Mode -eq 'upgrade') { return $true }
    return ($Item.originalStatus -eq 'UpdateAvailable')
}

function Sync-AppListState {
    param(
        $State,
        [string]$AppsJsonPath
    )

    $stored = Get-AppList -Path $AppsJsonPath
    $existingItems = @($State.AppItems)
    $prevMap = @{}
    foreach ($existing in $existingItems) {
        if ($existing.id) {
            $prevMap[([string]$existing.id).ToLowerInvariant()] = $existing
        }
    }

    $seen = @{}
    foreach ($app in $stored) {
        $key = ([string]$app.id).ToLowerInvariant()
        $prev = $prevMap[$key]
        if ($prev) {
            # Preserve the live object so installs that captured it still affect state.
            $prev.id               = $app.id
            $prev.name             = $app.name
            $prev.category         = $app.category
            $prev.type             = $app.type
            $prev.installCommand   = $app.installCommand
            $prev.checkCommand     = $app.checkCommand
        } else {
            [void]$State.AppItems.Add([hashtable]::Synchronized(@{
                id               = $app.id
                name             = $app.name
                category         = $app.category
                type             = $app.type
                installCommand   = $app.installCommand
                checkCommand     = $app.checkCommand
                status           = 'Ready'
                availableVersion = ''
                errorHint        = ''
            }))
        }
        $seen[$key] = $true
    }

    foreach ($existing in $existingItems) {
        $key = ([string]$existing.id).ToLowerInvariant()
        if (-not $seen.ContainsKey($key)) {
            [void]$State.AppItems.Remove($existing)
        }
    }
}

function Start-AsyncRefresh {
    param(
        $State,
        [string]$ScriptDir
    )

    if (-not (Try-BeginOperation -State $State -Name 'IsRefreshing')) { return }
    $State.StatusMessage = 'Checking installed apps and updates...'

    $script = {
        param($st, $svcPath, $scriptSvcPath, $ghSvcPath)
        try {
            . $svcPath
            . $scriptSvcPath
            . $ghSvcPath
            Update-SessionPath | Out-Null
            $installed = Get-InstalledWingetIds
            $upgrades = Get-WingetUpgrades
            foreach ($item in $st.AppItems) {
                if ($st.IsInstalling -and ($item.status -eq 'Installing' -or $item.status -eq 'Queued')) {
                    continue
                }
                if ($item.type -eq 'github') {
                    $isGhInstalled = Test-GitHubAppInstalled -RepoFullName $item.id
                    $item.status = if ($isGhInstalled) { 'Installed' } else { 'Ready' }
                    $item.availableVersion = ''
                    if ($isGhInstalled) { $item.errorHint = '' }
                    continue
                }
                if ($item.type -ne 'winget') {
                    $isCliInstalled = Test-CustomAppInstalled -Type $item.type -Id $item.id -CheckCommand $item.checkCommand
                    if ($isCliInstalled) {
                        $item.status = 'Installed'
                        $item.availableVersion = ''
                        $item.errorHint = ''
                    } else {
                        $item.status = 'Ready'
                        $item.availableVersion = ''
                    }
                    continue
                }
                if ($upgrades.ContainsKey($item.id)) {
                    $item.status = 'UpdateAvailable'
                    $item.availableVersion = $upgrades[$item.id]
                    $item.errorHint = ''
                } elseif ($installed.Contains($item.id)) {
                    $item.status = 'Installed'
                    $item.availableVersion = ''
                    $item.errorHint = ''
                } else {
                    $item.status = 'Ready'
                    $item.availableVersion = ''
                }
            }
            $st.StatusMessage = "Checked $($st.AppItems.Count) app(s)."
        } catch {
            $ts = Get-Date -Format 'HH:mm:ss'
            [void]$st.Logs.Add("[$ts] Refresh failed: $($_.Exception.Message)")
            $st.StatusMessage = 'Could not check installed apps.'
        } finally {
            $st.IsRefreshing = $false
            $st.InitialRefreshDone = $true
        }
    }

    Start-TrackedBackgroundScript -State $State -Script $script -Arguments @(
        $State,
        (Join-Path $ScriptDir 'WingetService.ps1'),
        (Join-Path $ScriptDir 'ScriptService.ps1'),
        (Join-Path $ScriptDir 'GitHubService.ps1')
    ) -Name 'status refresh' -ResetFlag 'IsRefreshing' | Out-Null
}

function Start-AsyncGitHubSearch {
    param(
        $State,
        [string]$ScriptDir,
        [string]$Query,
        [int]$Token = 0
    )

    $lock = $State.SyncRoot
    [System.Threading.Monitor]::Enter($lock)
    try {
        $State.GitHubToken = $Token
        $State.IsGitHubSearching = $true
        $State.GitHubQuery = $Query
        $State.GitHubResults = @()
        $State.GitHubError = ''
    } finally {
        [System.Threading.Monitor]::Exit($lock)
    }

    $script = {
        param($st, $ghPath, $q, $tok)
        try {
            . $ghPath
            $rows = Search-GitHubRepos -Query $q
            if ($st.GitHubToken -eq $tok) {
                $st.GitHubResults = @($rows)
            }
        } catch {
            if ($st.GitHubToken -eq $tok) {
                $st.GitHubError = $_.Exception.Message
            }
        } finally {
            if ($st.GitHubToken -eq $tok) {
                $st.IsGitHubSearching = $false
            }
        }
    }

    Start-TrackedBackgroundScript -State $State -Script $script -Arguments @(
        $State,
        (Join-Path $ScriptDir 'GitHubService.ps1'),
        $Query,
        $Token
    ) -Name 'GitHub search' -ResetFlag 'IsGitHubSearching' | Out-Null
}

function Start-AsyncSearch {
    param(
        $State,
        [string]$ScriptDir,
        [string]$Query,
        [int]$Token = 0
    )

    $lock = $State.SyncRoot
    [System.Threading.Monitor]::Enter($lock)
    try {
        $State.SearchToken = $Token
        $State.IsSearching = $true
        $State.SearchQuery = $Query
        $State.SearchResults = @()
        $State.SearchError = ''
    } finally {
        [System.Threading.Monitor]::Exit($lock)
    }

    $script = {
        param($st, $svcPath, $q, $tok)
        try {
            . $svcPath
            $rows = Search-WingetApps -Query $q
            if ($st.SearchToken -eq $tok) {
                $st.SearchResults = @($rows | Select-Object -First 40)
            }
        } catch {
            if ($st.SearchToken -eq $tok) {
                $st.SearchError = $_.Exception.Message
            }
        } finally {
            if ($st.SearchToken -eq $tok) {
                $st.IsSearching = $false
            }
        }
    }

    Start-TrackedBackgroundScript -State $State -Script $script -Arguments @(
        $State,
        (Join-Path $ScriptDir 'WingetService.ps1'),
        $Query,
        $Token
    ) -Name 'winget search' -ResetFlag 'IsSearching' | Out-Null
}

function Start-AsyncSnapshot {
    param(
        $State,
        [string]$ScriptDir
    )

    if (-not (Try-BeginOperation -State $State -Name 'IsSnapshotting')) { return }
    $State.SnapshotResults = @()
    $State.SnapshotError = ''

    $script = {
        param($st, $svcPath)
        try {
            . $svcPath
            $rows = Get-InstalledWingetApps
            $filtered = @($rows | Where-Object {
                $_.Id -and $_.Id -notmatch '^(MSIX\\|ARP\\)'
            } | Sort-Object Name)
            $st.SnapshotResults = $filtered
        } catch {
            $st.SnapshotError = $_.Exception.Message
        } finally {
            $st.IsSnapshotting = $false
        }
    }

    Start-TrackedBackgroundScript -State $State -Script $script -Arguments @(
        $State,
        (Join-Path $ScriptDir 'WingetService.ps1')
    ) -Name 'installed-app snapshot' -ResetFlag 'IsSnapshotting' | Out-Null
}

function Start-AsyncInstallBatch {
    param(
        $State,
        [string]$ScriptDir,
        [string[]]$Ids,
        [string]$Mode = 'install'
    )

    if (-not $Ids -or $Ids.Count -eq 0) {
        return [PSCustomObject]@{ Started = $false; Reason = 'No apps selected.' }
    }
    if (-not (Try-BeginOperation -State $State -Name 'IsInstalling')) {
        return [PSCustomObject]@{ Started = $false; Reason = 'An install batch is already running.' }
    }

    $queue = @()
    foreach ($id in $Ids) {
        foreach ($item in $State.AppItems) {
            if ([string]$item.id -and ([string]$item.id).Equals($id, [System.StringComparison]::OrdinalIgnoreCase)) {
                $item.originalStatus = [string]$item.status
                $item.originalAvailableVersion = [string]$item.availableVersion
                $item.status = 'Queued'
                $item.errorHint = ''
                $queue += $item
                break
            }
        }
    }
    if ($queue.Count -eq 0) {
        $State.IsInstalling = $false
        return [PSCustomObject]@{ Started = $false; Reason = 'None of the selected apps are in your list.' }
    }

    $State.CancelRequested = $false
    $State.BatchTotal = $queue.Count
    $State.BatchIndex = 0
    $State.CurrentAppName = ''
    $State.CurrentPercent = 0
    $State.CurrentLabel = ''
    $State.StatusMessage = "Starting batch ($($queue.Count) app(s))..."

    $script = {
        param($st, $webSvcPath, $svcPath, $scriptSvcPath, $ghSvcPath, $qItems, $batchMode)
        try {
            . $webSvcPath
            . $svcPath
            . $scriptSvcPath
            . $ghSvcPath
            Update-SessionPath | Out-Null
            for ($i = 0; $i -lt $qItems.Count; $i++) {
                if ($st.CancelRequested) {
                    for ($j = $i; $j -lt $qItems.Count; $j++) {
                        if ($qItems[$j].status -eq 'Queued') {
                            $qItems[$j].status = if ($qItems[$j].originalStatus) { $qItems[$j].originalStatus } else { 'Ready' }
                            $qItems[$j].availableVersion = [string]$qItems[$j].originalAvailableVersion
                        }
                    }
                    $ts = Get-Date -Format 'HH:mm:ss'
                    [void]$st.Logs.Add("[$ts] Installation cancelled by user.")
                    $st.StatusMessage = 'Installation cancelled.'
                    break
                }

                $current = $qItems[$i]
                $isGitHub = ($current.type -eq 'github')
                $isCustom = ($current.type -and $current.type -ne 'winget' -and -not $isGitHub)
                $isUpgrade = (-not $isCustom -and -not $isGitHub) -and (Test-InstallBatchUpgrade -Item $current -Mode $batchMode)
                $current.status = 'Installing'
                $st.BatchIndex = $i + 1
                $st.CurrentAppName = $current.name
                $st.CurrentPercent = 0
                $st.CurrentLabel = if ($isGitHub) { 'Fetching GitHub release...' } elseif ($isCustom) { "Running $($current.type) installer..." } elseif ($isUpgrade) { 'Preparing upgrade...' } else { 'Preparing install...' }
                $st.StatusMessage = "$(if ($isUpgrade) { 'Upgrading' } else { 'Installing' }) $($current.name) ($($i + 1) of $($qItems.Count))..."

                $ts = Get-Date -Format 'HH:mm:ss'
                [void]$st.Logs.Add("[$ts] $(if ($isUpgrade) { 'Upgrading' } else { 'Installing' }) $($current.name) ($($current.id)) [$($current.type)]...")

                try {
                    if ($isGitHub) {
                        $onGhLine = {
                            param($rawLine)
                            if (-not [string]::IsNullOrWhiteSpace($rawLine)) {
                                $st.CurrentLabel = $rawLine.Trim()
                                $t = Get-Date -Format 'HH:mm:ss'
                                [void]$st.Logs.Add("[$t] $($rawLine.Trim())")
                            }
                        }
                        $res = Install-GitHubReleaseApp -RepoFullName $current.id -OnOutput $onGhLine
                        Update-SessionPath | Out-Null
                    } elseif ($isCustom) {
                        $onCustomLine = {
                            param($rawLine)
                            if (-not [string]::IsNullOrWhiteSpace($rawLine)) {
                                $t = Get-Date -Format 'HH:mm:ss'
                                [void]$st.Logs.Add("[$t] $($rawLine.Trim())")
                            }
                        }
                        $res = Install-CustomApp -Type $current.type -Id $current.id -InstallCommand $current.installCommand -OnOutput $onCustomLine
                    } else {
                        $onLine = {
                            param($rawLine)
                            $parsed = ConvertFrom-WingetProgressLine -Line $rawLine
                            if ($parsed.Kind -eq 'Progress') {
                                $st.CurrentPercent = $parsed.Percent
                                $st.CurrentLabel = $parsed.Label
                            } elseif ($parsed.Kind -eq 'Log') {
                                $t = Get-Date -Format 'HH:mm:ss'
                                [void]$st.Logs.Add("[$t] $($parsed.Label)")
                                if ($parsed.Label -match 'Starting package install|Installing') {
                                    $st.CurrentLabel = 'Installing package...'
                                }
                            }
                        }
                        $res = Install-WingetApp -Id $current.id -Upgrade:$isUpgrade -OnOutput $onLine
                        Update-SessionPath | Out-Null
                    }

                    if ($res.Success) {
                        $current.status = 'Done'
                        $current.availableVersion = ''
                        $current.errorHint = ''
                        $st.CurrentPercent = 100
                        $t = Get-Date -Format 'HH:mm:ss'
                        [void]$st.Logs.Add("[$t] $($current.id) completed successfully.")
                    } else {
                        $current.status = 'Failed'
                        $current.errorHint = [string]$res.Hint
                        $t = Get-Date -Format 'HH:mm:ss'
                        [void]$st.Logs.Add("[$t] Failed $($current.id) (exit code $($res.ExitCode)). $($res.Hint)")
                    }
                } catch {
                    $current.status = 'Failed'
                    $current.errorHint = $_.Exception.Message
                    $t = Get-Date -Format 'HH:mm:ss'
                    [void]$st.Logs.Add("[$t] Failed $($current.id): $($_.Exception.Message)")
                }
            }

            if (-not $st.CancelRequested) {
                $t = Get-Date -Format 'HH:mm:ss'
                [void]$st.Logs.Add("[$t] Batch finished.")
                $st.StatusMessage = 'Batch finished.'
            }
        } catch {
            $t = Get-Date -Format 'HH:mm:ss'
            [void]$st.Logs.Add("[$t] Batch error: $($_.Exception.Message)")
            $st.StatusMessage = 'Batch encountered an error.'
        } finally {
            $st.IsInstalling = $false
            $st.CancelRequested = $false
        }
    }

    $started = Start-TrackedBackgroundScript -State $State -Script $script -Arguments @(
        $State,
        (Join-Path $ScriptDir 'WebServer.ps1'),
        (Join-Path $ScriptDir 'WingetService.ps1'),
        (Join-Path $ScriptDir 'ScriptService.ps1'),
        (Join-Path $ScriptDir 'GitHubService.ps1'),
        $queue,
        $Mode
    ) -Name 'install batch' -ResetFlag 'IsInstalling'

    if (-not $started) {
        foreach ($item in $queue) {
            $item.status = if ($item.originalStatus) { $item.originalStatus } else { 'Ready' }
            $item.availableVersion = [string]$item.originalAvailableVersion
            $item.errorHint = ''
        }
        return [PSCustomObject]@{ Started = $false; Reason = 'Could not start the install batch. Check the log.' }
    }

    return [PSCustomObject]@{ Started = $true; Reason = '' }
}

function Start-ResurrectWebServer {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootDir,
        [Parameter(Mandatory = $true)]
        [string]$ScriptDir,
        [switch]$NoBrowser,
        [int]$Port = 0,
        [string]$SessionToken = ''
    )

    $appsJsonPath = Join-Path $RootDir 'apps.json'
    $webDir = Join-Path $ScriptDir 'web'
    if ([string]::IsNullOrWhiteSpace($SessionToken)) {
        $SessionToken = New-ResurrectSessionToken
    }

    $endpoint = Start-HttpListenerOnLoopback -Port $Port
    $listener = $endpoint.Listener
    $port = $endpoint.Port
    $prefix = "http://127.0.0.1:$port/"

    $state = [hashtable]::Synchronized(@{
        AppItems                 = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        Logs                     = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        BackgroundJobs           = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        StoreLock                = New-Object object
        SessionToken             = $SessionToken
        IsRefreshing             = $false
        InitialRefreshDone       = $false
        IsInstalling             = $false
        CancelRequested          = $false
        BatchTotal               = 0
        BatchIndex               = 0
        CurrentAppName           = ''
        CurrentPercent           = 0
        CurrentLabel             = ''
        StatusMessage            = 'Ready.'
        IsSearching              = $false
        SearchToken              = 0
        SearchQuery              = ''
        SearchResults            = @()
        SearchError              = ''
        IsGitHubSearching        = $false
        GitHubToken              = 0
        GitHubQuery              = ''
        GitHubResults            = @()
        GitHubError              = ''
        IsSnapshotting           = $false
        SnapshotResults          = @()
        SnapshotError            = ''
        LastPingUtc              = [DateTime]::UtcNow
        StartupUtc               = [DateTime]::UtcNow
        Shutdown                 = $false
    })

    try {
        Sync-AppListState -State $state -AppsJsonPath $appsJsonPath
    } catch {
        Add-ServerLog -State $state -Message "Could not read apps.json: $($_.Exception.Message). Using an empty in-memory list; the file was not modified."
        $state.StatusMessage = 'Could not read apps.json. Your file was not changed.'
    }

    Add-ServerLog -State $state -Message "Resurrect web server started at $prefix"

    if (-not $NoBrowser) {
        $edgePath = Find-EdgeExecutable
        if ($edgePath) {
            Start-Process -FilePath $edgePath -ArgumentList @("--app=$prefix", '--window-size=1080,760') | Out-Null
        } else {
            Start-Process $prefix | Out-Null
        }
    }

    Start-AsyncRefresh -State $state -ScriptDir $ScriptDir

    $mimeTypes = @{
        '.html' = 'text/html; charset=utf-8'
        '.css'  = 'text/css; charset=utf-8'
        '.js'   = 'application/javascript; charset=utf-8'
        '.json' = 'application/json; charset=utf-8'
        '.svg'  = 'image/svg+xml'
        '.png'  = 'image/png'
    }

    try {
        while ($listener.IsListening -and -not $state.Shutdown) {
            Complete-BackgroundJobs -State $state

            $ctxTask = $listener.GetContextAsync()
            while (-not $ctxTask.AsyncWaitHandle.WaitOne(500)) {
                Complete-BackgroundJobs -State $state
                $elapsedSinceStart = ([DateTime]::UtcNow - $state.StartupUtc).TotalSeconds
                $elapsedSincePing = ([DateTime]::UtcNow - $state.LastPingUtc).TotalSeconds
                if ($elapsedSinceStart -gt 30 -and $elapsedSincePing -gt 120 -and -not $state.IsInstalling) {
                    Add-ServerLog -State $state -Message 'No clients connected; shutting down.'
                    $state.Shutdown = $true
                    break
                }
            }
            if ($state.Shutdown) { break }

            $ctx = $ctxTask.GetAwaiter().GetResult()
            $req = $ctx.Request
            $res = $ctx.Response
            $path = $req.Url.AbsolutePath
            $method = $req.HttpMethod.ToUpperInvariant()
            Update-ResurrectActivity -State $state

            try {
                if ($path.StartsWith('/api/', [System.StringComparison]::OrdinalIgnoreCase)) {
                    if (-not (Test-ResurrectRequestAuthorized -Request $req -State $state -Port $port)) {
                        Send-JsonResponse -Response $res -StatusCode 403 -Data @{ error = 'Forbidden: invalid session token or origin.' }
                        continue
                    }
                }

                if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/index.html' -or $path -eq '/styles.css' -or $path -eq '/app.js')) {
                    $rel = if ($path -eq '/') { 'index.html' } else { $path.TrimStart('/') }
                    $filePath = Join-Path $webDir $rel
                    if (Test-Path -LiteralPath $filePath) {
                        $ext = [System.IO.Path]::GetExtension($filePath).ToLowerInvariant()
                        $ctype = if ($mimeTypes.ContainsKey($ext)) { $mimeTypes[$ext] } else { 'application/octet-stream' }
                        $bytes = [System.IO.File]::ReadAllBytes($filePath)
                        if ($rel -eq 'index.html') {
                            $html = [System.Text.Encoding]::UTF8.GetString($bytes)
                            $html = $html.Replace('__RESURRECT_TOKEN__', $state.SessionToken)
                            $bytes = [System.Text.Encoding]::UTF8.GetBytes($html)
                        }
                        Send-HttpResponse -Response $res -StatusCode 200 -ContentType $ctype -Bytes $bytes
                    } else {
                        Send-JsonResponse -Response $res -StatusCode 404 -Data @{ error = 'Not found' }
                    }
                    continue
                }

                if ($method -eq 'GET' -and $path -eq '/api/state') {
                    $logPage = Get-LogPage -State $state -Since $req.QueryString['since']
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{
                        apps                = @(Get-AppStatePayload -State $state)
                        isRefreshing        = $state.IsRefreshing
                        initialRefreshDone = $state.InitialRefreshDone
                        isInstalling        = $state.IsInstalling
                        cancelRequested     = $state.CancelRequested
                        batchTotal          = $state.BatchTotal
                        batchIndex          = $state.BatchIndex
                        currentAppName      = $state.CurrentAppName
                        currentPercent      = $state.CurrentPercent
                        currentLabel        = $state.CurrentLabel
                        statusMessage       = [string]$state.StatusMessage
                        isSearching         = $state.IsSearching
                        searchToken         = $state.SearchToken
                        searchQuery         = $state.SearchQuery
                        searchResults       = @($state.SearchResults)
                        searchError         = $state.SearchError
                        isGitHubSearching   = $state.IsGitHubSearching
                        gitHubToken         = $state.GitHubToken
                        gitHubQuery         = $state.GitHubQuery
                        gitHubResults       = @($state.GitHubResults)
                        gitHubError         = $state.GitHubError
                        isSnapshotting      = $state.IsSnapshotting
                        snapshotResults     = @($state.SnapshotResults)
                        snapshotError       = $state.SnapshotError
                        logs                = $logPage.Logs
                        logTotal            = $logPage.Total
                    }
                    continue
                }

                if ($method -eq 'GET' -and $path -eq '/api/catalog') {
                    $catalog = Get-CuratedCatalog
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{ packs = @($catalog) }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/ping') {
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{ ok = $true }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/shutdown') {
                    $state.Shutdown = $true
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{ ok = $true }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/refresh') {
                    Start-AsyncRefresh -State $state -ScriptDir $ScriptDir
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{ ok = $true }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/search') {
                    $body = Read-JsonBody -Request $req
                    $q = if ($body -and $body.query) { [string]$body.query } else { '' }
                    $tok = if ($body -and $null -ne $body.token) { [int]$body.token } else { $state.SearchToken + 1 }
                    if ([string]::IsNullOrWhiteSpace($q)) {
                        Send-JsonResponse -Response $res -StatusCode 400 -Data @{ error = 'Query is required.' }
                        continue
                    }
                    Start-AsyncSearch -State $state -ScriptDir $ScriptDir -Query $q.Trim() -Token $tok
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{ ok = $true; token = $tok }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/github/search') {
                    $body = Read-JsonBody -Request $req
                    $q = if ($body -and $body.query) { [string]$body.query } else { '' }
                    $tok = if ($body -and $null -ne $body.token) { [int]$body.token } else { $state.GitHubToken + 1 }
                    if ([string]::IsNullOrWhiteSpace($q)) {
                        Send-JsonResponse -Response $res -StatusCode 400 -Data @{ error = 'Query is required.' }
                        continue
                    }
                    Start-AsyncGitHubSearch -State $state -ScriptDir $ScriptDir -Query $q.Trim() -Token $tok
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{ ok = $true; token = $tok }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/snapshot') {
                    Start-AsyncSnapshot -State $state -ScriptDir $ScriptDir
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{ ok = $true }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/apps/add') {
                    $body = Read-JsonBody -Request $req
                    $incoming = if ($body -and $body.apps) { @($body.apps) } else { @() }
                    $storeLock = $state.StoreLock
                    [System.Threading.Monitor]::Enter($storeLock)
                    try {
                        if ($state.IsInstalling) {
                            Send-JsonResponse -Response $res -StatusCode 409 -Data @{ error = 'Cannot change the app list while an install is running.' }
                            continue
                        }
                        $current = Get-AppList -Path $appsJsonPath
                        $merged = Merge-AppEntries -Existing $current -Incoming $incoming
                        Save-AppList -Path $appsJsonPath -Apps $merged.Apps
                        Sync-AppListState -State $state -AppsJsonPath $appsJsonPath
                        Add-ServerLog -State $state -Message "Added $($merged.Added) app(s) to apps.json ($($merged.Skipped) already present)."
                    } finally {
                        [System.Threading.Monitor]::Exit($storeLock)
                    }
                    Start-AsyncRefresh -State $state -ScriptDir $ScriptDir
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{
                        ok      = $true
                        added   = $merged.Added
                        skipped = $merged.Skipped
                    }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/apps/remove') {
                    $body = Read-JsonBody -Request $req
                    $ids = if ($body -and $body.ids) { @($body.ids) } else { @() }
                    $storeLock = $state.StoreLock
                    [System.Threading.Monitor]::Enter($storeLock)
                    try {
                        if ($state.IsInstalling) {
                            Send-JsonResponse -Response $res -StatusCode 409 -Data @{ error = 'Cannot change the app list while an install is running.' }
                            continue
                        }
                        $current = Get-AppList -Path $appsJsonPath
                        foreach ($id in $ids) {
                            $current = Remove-AppEntry -Apps $current -Id ([string]$id)
                        }
                        Save-AppList -Path $appsJsonPath -Apps $current
                        Sync-AppListState -State $state -AppsJsonPath $appsJsonPath
                        Add-ServerLog -State $state -Message "Removed $($ids.Count) app(s) from apps.json."
                    } finally {
                        [System.Threading.Monitor]::Exit($storeLock)
                    }
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{ ok = $true }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/install') {
                    $body = Read-JsonBody -Request $req
                    $ids = if ($body -and $body.ids) { @($body.ids | ForEach-Object { [string]$_ }) } else { @() }
                    $mode = if ($body -and $body.mode) { [string]$body.mode } else { 'install' }
                    if ($ids.Count -eq 0) {
                        Send-JsonResponse -Response $res -StatusCode 400 -Data @{ error = 'No apps selected.' }
                        continue
                    }
                    if ($mode -notin @('install', 'upgrade')) {
                        Send-JsonResponse -Response $res -StatusCode 400 -Data @{ error = 'Invalid install mode.' }
                        continue
                    }
                    $startResult = Start-AsyncInstallBatch -State $state -ScriptDir $ScriptDir -Ids $ids -Mode $mode
                    if (-not $startResult.Started) {
                        $status = if ($startResult.Reason -match 'already running') { 409 } else { 400 }
                        Send-JsonResponse -Response $res -StatusCode $status -Data @{ error = $startResult.Reason }
                        continue
                    }
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{ ok = $true }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/install/cancel') {
                    if ($state.IsInstalling) {
                        $state.CancelRequested = $true
                        $state.StatusMessage = 'Cancelling after current app finishes...'
                    }
                    Send-JsonResponse -Response $res -StatusCode 200 -Data @{ ok = $true }
                    continue
                }

                Send-JsonResponse -Response $res -StatusCode 404 -Data @{ error = 'Unknown route.' }
            } catch {
                $detail = $_.Exception.Message
                Add-ServerLog -State $state -Message "Request $method $path failed: $detail"
                try {
                    if ($res.OutputStream.CanWrite) {
                        if ($detail -match 'Content-Type|too large|Invalid JSON|required|selected|Invalid install mode|Unsupported app type|Invalid .* (package id|repository name)|Cannot change the app list') {
                            Send-JsonResponse -Response $res -StatusCode 400 -Data @{ error = $detail }
                        } else {
                            Send-JsonResponse -Response $res -StatusCode 500 -Data @{ error = 'Internal server error. Check the Resurrect log.' }
                        }
                    }
                } catch {
                    # The client may have disconnected; never let error handling kill the listener loop.
                }
            }
        }
    } finally {
        foreach ($job in @($state.BackgroundJobs)) {
            try { $job.PowerShell.Dispose() } catch {}
        }
        try { $listener.Stop() } catch {}
        try { $listener.Close() } catch {}
    }
}
