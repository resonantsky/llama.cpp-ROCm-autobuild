<#
.SYNOPSIS
    Clean, isolated installer for Pi Coding Agent 1.x (@earendil-works/pi-coding-agent) on Windows.

.PARAMETER Method
    Official    - (Default) Uses https://pi.dev/install.ps1 (pinned deps, supports `pi update`).
    NpmIsolated - Installs into -InstallDir via `npm --prefix` with `--ignore-scripts` (isolated from global npm).
    NpmGlobal   - Installs globally via `npm -g --ignore-scripts @earendil-works/pi-coding-agent`.

.PARAMETER InstallDir
    Target folder when using -Method NpmIsolated (default: $env:LOCALAPPDATA\pi-1x).

.PARAMETER SkipCleanup
    Keep any existing global @mariozechner or @earendil-works npm installs/shims.
#>
[CmdletBinding()]
param(
    [ValidateSet('Official', 'NpmIsolated', 'NpmGlobal')]
    [string]$Method = 'Official',

    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'pi-1x'),

    [switch]$SkipCleanup
)

$ErrorActionPreference = 'Stop'
$MinNodeVersion = [version]'22.19.0'

function Refresh-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath    = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path    = ($machinePath, $userPath -join ';').Trim(';')
}

function Add-UserPathEntry {
    param([Parameter(Mandatory)][string]$Dir)
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $entries  = @($userPath -split ';' | Where-Object { $_ -and $_.Trim() -ne '' })
    if ($entries -notcontains $Dir) {
        $newPath = ($entries + $Dir) -join ';'
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
        Refresh-SessionPath
        Write-Host "Added to User PATH: $Dir" -ForegroundColor DarkGray
    }
}

function Assert-NodeVersion {
    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
    if (-not $nodeCmd) {
        throw "Node.js >= $MinNodeVersion is required for -Method $Method, but 'node' was not found on PATH."
    }
    $rawVer = (& node -v).Trim().TrimStart('v')
    $cleanVer = [version](($rawVer -split '-')[0])
    if ($cleanVer -lt $MinNodeVersion) {
        throw "Node.js $cleanVer found, but Pi 1.x requires >= $MinNodeVersion."
    }
    Write-Host "Node.js v$cleanVer detected ($($nodeCmd.Source))." -ForegroundColor Green
}

function Remove-LegacyNpmPi {
    $npmBin = Join-Path $env:APPDATA 'npm'
    if (Test-Path $npmBin) {
        Get-ChildItem -Path $npmBin -Filter 'pi*' -ErrorAction SilentlyContinue |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }
    $npmModules = Join-Path $npmBin 'node_modules'
    foreach ($legacy in @('@mariozechner', '@earendil-works')) {
        $target = Join-Path $npmModules $legacy
        if (Test-Path $target) {
            Write-Host "Removing leftover npm folder: $target" -ForegroundColor Yellow
            Remove-Item -Recurse -Force $target -ErrorAction SilentlyContinue
        }
    }
}

Write-Host "=== Pi 1.x Installer (Method: $Method) ===" -ForegroundColor Cyan

if (-not $SkipCleanup) {
    Remove-LegacyNpmPi
}

switch ($Method) {
    'Official' {
        Write-Host 'Running official Pi 1.x installer (https://pi.dev/install.ps1)...' -ForegroundColor Cyan
        Invoke-RestMethod 'https://pi.dev/install.ps1' | Invoke-Expression
        Refresh-SessionPath
    }

    'NpmIsolated' {
        Assert-NodeVersion
        if (Test-Path $InstallDir) {
            Write-Host "Refreshing isolated directory: $InstallDir" -ForegroundColor Yellow
            Remove-Item -Recurse -Force $InstallDir
        }
        New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null

        Write-Host "Installing @earendil-works/pi-coding-agent into $InstallDir (--ignore-scripts)..." -ForegroundColor Cyan
        & npm install --prefix $InstallDir --no-save --ignore-scripts @earendil-works/pi-coding-agent
        if ($LASTEXITCODE -ne 0) { throw "npm install failed with exit code $LASTEXITCODE." }

        $binDir = Join-Path $InstallDir 'node_modules\.bin'
        Add-UserPathEntry -Dir $binDir
    }

    'NpmGlobal' {
        Assert-NodeVersion
        Write-Host 'Installing @earendil-works/pi-coding-agent globally (--ignore-scripts)...' -ForegroundColor Cyan
        & npm install -g --ignore-scripts @earendil-works/pi-coding-agent
        if ($LASTEXITCODE -ne 0) { throw "npm install failed with exit code $LASTEXITCODE." }
        Refresh-SessionPath
    }
}

$piCmd = Get-Command pi -ErrorAction SilentlyContinue
if (-not $piCmd) {
    throw "Installation finished, but 'pi' is not on PATH yet. Close and reopen your terminal, then run 'pi --version'."
}

$piVersion = (& pi --version).Trim()
Write-Host "`nSuccess: Pi $piVersion installed at $($piCmd.Source)" -ForegroundColor Green
Write-Host "Next: cd into a project folder, run 'pi', then run '/login' to connect a model." -ForegroundColor Gray