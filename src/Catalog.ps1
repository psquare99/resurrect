<#
.SYNOPSIS
    Curated starter packs and popular essential apps for first-time PC setup.
#>

function Get-CuratedCatalog {
    return @(
        [PSCustomObject]@{
            id          = 'essential'
            name        = 'Fresh PC Essentials'
            description = 'Core browsers, media, archive, and everyday utilities for any new Windows install.'
            apps        = @(
                [PSCustomObject]@{ id = 'Mozilla.Firefox'; name = 'Mozilla Firefox'; category = 'Browsers' },
                [PSCustomObject]@{ id = 'Brave.Brave'; name = 'Brave Browser'; category = 'Browsers' },
                [PSCustomObject]@{ id = 'VideoLAN.VLC'; name = 'VLC media player'; category = 'Media' },
                [PSCustomObject]@{ id = '7zip.7zip'; name = '7-Zip'; category = 'Utilities' },
                [PSCustomObject]@{ id = 'Microsoft.PowerToys'; name = 'Microsoft PowerToys'; category = 'Utilities' },
                [PSCustomObject]@{ id = 'Bitwarden.Bitwarden'; name = 'Bitwarden'; category = 'Utilities' }
            )
        },
        [PSCustomObject]@{
            id          = 'developer'
            name        = 'Developer Workstation'
            description = 'Editors, version control, runtimes, and modern terminal tooling.'
            apps        = @(
                [PSCustomObject]@{ id = 'Microsoft.VisualStudioCode'; name = 'Visual Studio Code'; category = 'Dev Tools' },
                [PSCustomObject]@{ id = 'Git.Git'; name = 'Git'; category = 'CLI & Runtimes' },
                [PSCustomObject]@{ id = 'OpenJS.NodeJS.LTS'; name = 'Node.js LTS'; category = 'CLI & Runtimes' },
                [PSCustomObject]@{ id = 'Python.Python.3.12'; name = 'Python 3.12'; category = 'CLI & Runtimes' },
                [PSCustomObject]@{ id = 'Microsoft.WindowsTerminal'; name = 'Windows Terminal'; category = 'Dev Tools' },
                [PSCustomObject]@{ id = 'Docker.DockerDesktop'; name = 'Docker Desktop'; category = 'Dev Tools' },
                [PSCustomObject]@{ id = 'Google.Antigravity'; name = 'Antigravity'; category = 'Dev Tools' }
            )
        },
        [PSCustomObject]@{
            id          = 'mobile-cli'
            name        = 'Mobile & CLI Toolchains'
            description = 'Android, Flutter, and command-line developer utilities.'
            apps        = @(
                [PSCustomObject]@{ id = 'Google.AndroidStudio'; name = 'Android Studio'; category = 'Dev Tools'; type = 'winget' },
                [PSCustomObject]@{ id = 'Google.Flutter'; name = 'Flutter SDK'; category = 'CLI & Runtimes'; type = 'winget' },
                [PSCustomObject]@{ id = 'GitHub.cli'; name = 'GitHub CLI'; category = 'CLI & Runtimes'; type = 'winget' },
                [PSCustomObject]@{ id = 'jqlang.jq'; name = 'jq'; category = 'CLI & Runtimes'; type = 'winget' },
                [PSCustomObject]@{
                    id             = 'uv-cli'
                    name           = 'uv (Python Package Manager)'
                    category       = 'CLI & Runtimes'
                    type           = 'script'
                    installCommand = 'powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"'
                    checkCommand   = 'uv --version'
                },
                [PSCustomObject]@{ id = 'pnpm'; name = 'pnpm (via npm)'; category = 'CLI & Runtimes'; type = 'npm' },
                [PSCustomObject]@{ id = 'typescript'; name = 'TypeScript (via npm)'; category = 'CLI & Runtimes'; type = 'npm' }
            )
        },
        [PSCustomObject]@{
            id          = 'gaming-media'
            name        = 'Gaming & Communication'
            description = 'Launchers, voice chat, and streaming essentials.'
            apps        = @(
                [PSCustomObject]@{ id = 'Valve.Steam'; name = 'Steam'; category = 'Gaming' },
                [PSCustomObject]@{ id = 'Discord.Discord'; name = 'Discord'; category = 'Communication' },
                [PSCustomObject]@{ id = 'OBSProject.OBSStudio'; name = 'OBS Studio'; category = 'Media' },
                [PSCustomObject]@{ id = 'Spotify.Spotify'; name = 'Spotify'; category = 'Media' }
            )
        }
    )
}
