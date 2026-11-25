<#
.SYNOPSIS
    Main WPF GUI controller for Resurrect.
#>

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir
$appsJsonPath = Join-Path $rootDir 'apps.json'

. (Join-Path $scriptDir 'AppStore.ps1')
. (Join-Path $scriptDir 'WingetService.ps1')

function Load-XamlWindow {
    param([string]$Path)
    $xamlText = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    $reader = [System.Xml.XmlReader]::Create((New-Object System.IO.StringReader($xamlText)))
    return [System.Windows.Markup.XamlReader]::Load($reader)
}

function Start-BackgroundJob {
    param(
        [scriptblock]$Work,
        [object[]]$ArgumentList = @(),
        [scriptblock]$OnTick,
        [scriptblock]$OnComplete,
        [scriptblock]$OnError
    )

    $ps = [PowerShell]::Create()
    [void]$ps.AddScript($Work)
    foreach ($arg in $ArgumentList) {
        [void]$ps.AddArgument($arg)
    }

    $handle = $ps.BeginInvoke()

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(80)
    $timer.Tag = @{
        PS         = $ps
        Handle     = $handle
        OnTick     = $OnTick
        OnComplete = $OnComplete
        OnError    = $OnError
    }

    $timer.Add_Tick({
        param($sender, $e)
        $state = $sender.Tag
        if ($state.OnTick) {
            & $state.OnTick
        }
        if (-not $state.Handle.IsCompleted) {
            return
        }

        $sender.Stop()
        try {
            $result = $state.PS.EndInvoke($state.Handle)
            if ($state.PS.HadErrors -and $state.PS.Streams.Error.Count -gt 0) {
                $errMsg = ($state.PS.Streams.Error | ForEach-Object { $_.ToString() }) -join "`r`n"
                if ($state.OnError) { & $state.OnError $errMsg }
            } elseif ($state.OnComplete) {
                & $state.OnComplete $result
            }
        } catch {
            if ($state.OnError) { & $state.OnError $_.Exception.Message }
        } finally {
            $state.PS.Dispose()
        }
    })

    $timer.Start()
}

$window = Load-XamlWindow -Path (Join-Path $scriptDir 'MainWindow.xaml')

$addAppBtn = $window.FindName('AddAppButton')
$removeBtn = $window.FindName('RemoveSelectedButton')
$selectAllBtn = $window.FindName('SelectAllButton')
$deselectAllBtn = $window.FindName('DeselectAllButton')
$refreshBtn = $window.FindName('RefreshButton')
$installBtn = $window.FindName('InstallButton')
$appsGrid = $window.FindName('AppsGrid')
$statusText = $window.FindName('StatusText')
$installProgress = $window.FindName('InstallProgress')
$logBox = $window.FindName('LogBox')

$script:AppItems = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$appsGrid.ItemsSource = $script:AppItems
$script:IsInstalling = $false
$script:CancelRequested = $false

function Write-AppLog {
    param([string]$Message)
    $timestamp = Get-Date -Format 'HH:mm:ss'
    $logBox.AppendText("[$timestamp] $Message`r`n")
    $logBox.ScrollToEnd()
}

function Set-ToolbarEnabled {
    param([bool]$Enabled)
    $addAppBtn.IsEnabled = $Enabled
    $removeBtn.IsEnabled = $Enabled
    $selectAllBtn.IsEnabled = $Enabled
    $deselectAllBtn.IsEnabled = $Enabled
    $refreshBtn.IsEnabled = $Enabled
}

function Load-AppsFromStore {
    $script:AppItems.Clear()
    try {
        $stored = Get-AppList -Path $appsJsonPath
    } catch {
        [System.Windows.MessageBox]::Show(
            $_.Exception.Message,
            'Resurrect — Warning',
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Warning
        ) | Out-Null
        $stored = @()
        Save-AppList -Path $appsJsonPath -Apps $stored
    }

    foreach ($app in $stored) {
        $script:AppItems.Add([PSCustomObject]@{
            IsSelected = $true
            Name       = $app.name
            Id         = $app.id
            Status     = 'Ready'
        })
    }
}

function Refresh-InstalledStatus {
    if ($script:AppItems.Count -eq 0) {
        $statusText.Text = 'Your list is empty. Click "+ Add App" to add programs.'
        return
    }

    $statusText.Text = 'Checking installed apps...'
    $refreshBtn.IsEnabled = $false
    $servicePath = Join-Path $scriptDir 'WingetService.ps1'

    Start-BackgroundJob -Work {
        param($svcPath)
        . $svcPath
        return ,(Get-InstalledWingetIds)
    } -ArgumentList @($servicePath) -OnComplete {
        param($result)
        $installedIds = $result | Select-Object -First 1
        foreach ($item in $script:AppItems) {
            if ($installedIds -and $installedIds.Contains($item.Id)) {
                $item.Status = 'Installed'
                $item.IsSelected = $false
            } else {
                $item.Status = 'Ready'
                $item.IsSelected = $true
            }
        }
        $appsGrid.Items.Refresh()
        $statusText.Text = "Loaded $($script:AppItems.Count) app(s)."
        $refreshBtn.IsEnabled = -not $script:IsInstalling
    } -OnError {
        param($err)
        Write-AppLog "Status check failed: $err"
        $statusText.Text = 'Could not check installed apps.'
        $refreshBtn.IsEnabled = -not $script:IsInstalling
    }
}

function Start-InstallQueue {
    param(
        [object[]]$Queue,
        [int]$Index,
        [int]$Total
    )

    if ($script:CancelRequested -or $Index -ge $Queue.Count) {
        $script:IsInstalling = $false
        $wasCancelled = $script:CancelRequested
        $script:CancelRequested = $false

        foreach ($remaining in $Queue) {
            if ($remaining.Status -eq 'Queued') {
                $remaining.Status = 'Ready'
            }
        }
        $appsGrid.Items.Refresh()

        $installBtn.Content = 'Install Selected'
        $installBtn.IsEnabled = $true
        Set-ToolbarEnabled -Enabled $true

        $installProgress.IsIndeterminate = $false
        if ($wasCancelled) {
            $statusText.Text = 'Installation cancelled.'
            Write-AppLog 'Installation cancelled by user.'
        } else {
            $installProgress.Value = 100
            $statusText.Text = 'Installation batch finished.'
            Write-AppLog 'Installation batch finished.'
        }
        return
    }

    $current = $Queue[$Index]
    $current.Status = 'Installing...'
    $appsGrid.Items.Refresh()
    $installProgress.IsIndeterminate = $true
    $installProgress.Value = 0
    $statusText.Text = "Starting $($current.Name) ($($Index + 1) of $Total)..."
    Write-AppLog "Installing $($current.Name) ($($current.Id))..."

    $servicePath = Join-Path $scriptDir 'WingetService.ps1'
    $lineQueue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'

    $script:InstallState = @{
        Queue     = $Queue
        Index     = $Index
        Total     = $Total
        Current   = $current
        LineQueue = $lineQueue
    }

    $script:DrainInstallQueue = {
        $st = $script:InstallState
        if (-not $st) { return }
        $rawLine = $null
        while ($st.LineQueue.TryDequeue([ref]$rawLine)) {
            $parsed = ConvertFrom-WingetProgressLine -Line $rawLine
            if ($parsed.Kind -eq 'Progress') {
                $installProgress.IsIndeterminate = $false
                $installProgress.Value = $parsed.Percent
                $statusText.Text = "Downloading $($st.Current.Name) ($($st.Index + 1) of $($st.Total))... $($parsed.Label) ($($parsed.Percent)%)"
            } elseif ($parsed.Kind -eq 'Log') {
                Write-AppLog $parsed.Label
                if ($parsed.Label -match 'Starting package install|Installing') {
                    $installProgress.IsIndeterminate = $true
                    $statusText.Text = "Installing $($st.Current.Name) ($($st.Index + 1) of $($st.Total))..."
                }
            }
        }
    }

    Start-BackgroundJob -Work {
        param($svcPath, $appId, $outQueue)
        . $svcPath
        $cb = {
            param($line)
            $outQueue.Enqueue($line)
        }
        return (Install-WingetApp -Id $appId -OnOutput $cb)
    } -ArgumentList @($servicePath, $current.Id, $lineQueue) -OnTick $script:DrainInstallQueue -OnComplete {
        param($result)
        & $script:DrainInstallQueue
        $st = $script:InstallState
        $installProgress.IsIndeterminate = $false
        $res = $result | Select-Object -First 1
        if ($res.Success) {
            $st.Current.Status = 'Done'
            $st.Current.IsSelected = $false
            $installProgress.Value = 100
            Write-AppLog "Installed $($st.Current.Id) successfully."
        } else {
            $st.Current.Status = 'Failed'
            Write-AppLog "Failed $($st.Current.Id) (exit code $($res.ExitCode))."
        }
        $appsGrid.Items.Refresh()
        Start-InstallQueue -Queue $st.Queue -Index ($st.Index + 1) -Total $st.Total
    } -OnError {
        param($err)
        & $script:DrainInstallQueue
        $st = $script:InstallState
        $installProgress.IsIndeterminate = $false
        $st.Current.Status = 'Failed'
        $appsGrid.Items.Refresh()
        Write-AppLog "Error installing $($st.Current.Id): $err"
        Start-InstallQueue -Queue $st.Queue -Index ($st.Index + 1) -Total $st.Total
    }
}

$selectAllBtn.Add_Click({
    foreach ($item in $script:AppItems) { $item.IsSelected = $true }
    $appsGrid.Items.Refresh()
})

$deselectAllBtn.Add_Click({
    foreach ($item in $script:AppItems) { $item.IsSelected = $false }
    $appsGrid.Items.Refresh()
})

$refreshBtn.Add_Click({
    Refresh-InstalledStatus
})

$removeBtn.Add_Click({
    $checked = @($script:AppItems | Where-Object { $_.IsSelected })
    if ($checked.Count -eq 0) {
        [System.Windows.MessageBox]::Show('Check one or more apps to remove from your list.', 'Resurrect') | Out-Null
        return
    }

    $confirm = [System.Windows.MessageBox]::Show(
        "Remove $($checked.Count) checked app(s) from your personal list?",
        'Confirm Remove',
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Question
    )
    if ($confirm -ne [System.Windows.MessageBoxResult]::Yes) {
        return
    }

    $currentApps = Get-AppList -Path $appsJsonPath
    foreach ($item in $checked) {
        $currentApps = Remove-AppEntry -Apps $currentApps -Id $item.Id
    }
    Save-AppList -Path $appsJsonPath -Apps $currentApps
    Write-AppLog "Removed $($checked.Count) app(s) from apps.json."
    Load-AppsFromStore
    Refresh-InstalledStatus
})

$addAppBtn.Add_Click({
    $dialog = Load-XamlWindow -Path (Join-Path $scriptDir 'AddAppDialog.xaml')
    $dialog.Owner = $window

    $searchBox = $dialog.FindName('SearchBox')
    $searchBtn = $dialog.FindName('SearchButton')
    $searchStatus = $dialog.FindName('SearchStatusText')
    $resultsGrid = $dialog.FindName('ResultsGrid')
    $addBtn = $dialog.FindName('AddButton')
    $closeBtn = $dialog.FindName('CloseButton')

    $resultsGrid.Add_SelectionChanged({
        $addBtn.IsEnabled = ($null -ne $resultsGrid.SelectedItem)
    })

    $searchBtn.Add_Click({
        $query = $searchBox.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($query)) {
            $searchStatus.Text = 'Please enter an app name to search.'
            return
        }

        $searchBtn.IsEnabled = $false
        $addBtn.IsEnabled = $false
        $resultsGrid.ItemsSource = $null
        $searchStatus.Text = "Searching winget for '$query'..."
        $servicePath = Join-Path $scriptDir 'WingetService.ps1'

        Start-BackgroundJob -Work {
            param($svcPath, $q)
            . $svcPath
            Search-WingetApps -Query $q
        } -ArgumentList @($servicePath, $query) -OnComplete {
            param($result)
            $rows = @($result)
            $resultsGrid.ItemsSource = $rows
            if ($rows.Count -eq 0) {
                $searchStatus.Text = "No packages found for '$query'."
            } else {
                $searchStatus.Text = "Found $($rows.Count) package(s). Select one and click Add to List."
            }
            $searchBtn.IsEnabled = $true
        } -OnError {
            param($err)
            $searchStatus.Text = "Search failed: $err"
            $searchBtn.IsEnabled = $true
        }
    })

    $addBtn.Add_Click({
        $selected = $resultsGrid.SelectedItem
        if (-not $selected) { return }

        try {
            $currentApps = Get-AppList -Path $appsJsonPath
            $updated = Add-AppEntry -Apps $currentApps -Id $selected.Id -Name $selected.Name
            Save-AppList -Path $appsJsonPath -Apps $updated
            $searchStatus.Text = "Added '$($selected.Name)' ($($selected.Id)) to your list."
            Write-AppLog "Added $($selected.Name) ($($selected.Id)) to apps.json."

            $script:AppItems.Add([PSCustomObject]@{
                IsSelected = $true
                Name       = $selected.Name
                Id         = $selected.Id
                Status     = 'Ready'
            })
            $appsGrid.Items.Refresh()
            $statusText.Text = "Loaded $($script:AppItems.Count) app(s)."
        } catch {
            $searchStatus.Text = $_.Exception.Message
        }
    })

    $closeBtn.Add_Click({ $dialog.Close() })
    $searchBox.Focus() | Out-Null
    $dialog.ShowDialog() | Out-Null
})

$installBtn.Add_Click({
    if ($script:IsInstalling) {
        $script:CancelRequested = $true
        $installBtn.IsEnabled = $false
        $statusText.Text = 'Cancelling after current app finishes...'
        return
    }

    $queue = @($script:AppItems | Where-Object { $_.IsSelected })
    if ($queue.Count -eq 0) {
        [System.Windows.MessageBox]::Show('Please select at least one app to install.', 'Resurrect') | Out-Null
        return
    }

    $script:IsInstalling = $true
    $script:CancelRequested = $false
    $installProgress.Value = 0
    Set-ToolbarEnabled -Enabled $false
    $installBtn.Content = 'Cancel'

    foreach ($item in $queue) {
        $item.Status = 'Queued'
    }
    $appsGrid.Items.Refresh()

    Start-InstallQueue -Queue $queue -Index 0 -Total $queue.Count
})

$window.Add_ContentRendered({
    Load-AppsFromStore
    Refresh-InstalledStatus
})

[void]$window.ShowDialog()
