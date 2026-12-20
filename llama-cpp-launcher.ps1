<#
.SYNOPSIS
    Maintains the script folder layout, downloads curated GGUF models with
    companion mmproj/MTP files, updates config\presets.ini, and optionally
    launches llama-rocm.ps1.
#>

[CmdletBinding()]
param(
    [string]$BaseDir    = $PSScriptRoot,
    [string]$RocmScript,
    [string]$GpuTarget,
    [int]   $Port       = 8080
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (-not $PSBoundParameters.ContainsKey('RocmScript')) {
    $RocmScript = Join-Path $BaseDir "llama-rocm.ps1"
}

function Write-Step($Msg) {
    Write-Host "`n============================================================" -ForegroundColor DarkCyan
    Write-Host " $Msg" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor DarkCyan
}

function Download-FileWithResume {
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$OutFile
    )
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        Write-Host "Downloading -> $OutFile" -ForegroundColor Gray
        & curl.exe -L -C - --fail --retry 3 --retry-delay 3 --progress-bar -o "$OutFile" "$Url"
        if ($LASTEXITCODE -ne 0) {
            throw "curl.exe failed with exit code $LASTEXITCODE while downloading $Url"
        }
    } else {
        Write-Host "Downloading via Invoke-WebRequest -> $OutFile" -ForegroundColor Gray
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing
    }
}

# ==============================================================================
# PHASE 1: FOLDER PROVISIONING & ROCM RUNTIME CHECK
# ==============================================================================
Write-Step "Phase 1/3: Maintaining Installation Folder Structure"

$Dirs = @{
    Base   = $BaseDir
    Models = Join-Path $BaseDir "models"
    Config = Join-Path $BaseDir "config"
    Logs   = Join-Path $BaseDir "logs"
    Tmp    = Join-Path $BaseDir "tmp"
}

foreach ($key in $Dirs.Keys) {
    if (-not (Test-Path $Dirs[$key])) {
        New-Item -ItemType Directory -Path $Dirs[$key] -Force | Out-Null
        Write-Host "Created: $($Dirs[$key])" -ForegroundColor Green
    } else {
        Write-Host "Exists : $($Dirs[$key])" -ForegroundColor DarkGray
    }
}

$PresetFile   = Join-Path $Dirs.Config "presets.ini"
$RocmServer   = Join-Path $BaseDir "build-rocm\bin\llama-server.exe"
$RocmServerRl = Join-Path $BaseDir "build-rocm\bin\Release\llama-server.exe"
$HasRocmBuild = (Test-Path $RocmServer) -or (Test-Path $RocmServerRl)

Write-Host "ROCm script : $(if (Test-Path $RocmScript) { $RocmScript } else { 'MISSING - place llama-rocm.ps1 in ' + $BaseDir })"
Write-Host "ROCm binary : $(if ($HasRocmBuild) { 'Built (build-rocm\bin\llama-server.exe)' } else { 'Not built yet (llama-rocm.ps1 will build on first launch)' })"

# ==============================================================================
# PHASE 2: MODEL CATALOG & DOWNLOAD (WITH COMPANION MMPROJ / MTP FILES)
# ==============================================================================
Write-Step "Phase 2/3: Choose Models to Download"

$ModelCatalog = @(
    [PSCustomObject]@{
        Id          = "1"
        Name        = "Qwen4-35B-A3B Uncensored (AD-Q4_K_M + mmproj)"
        PresetId    = "qwen4-35b-a3b-uncensored"
        SizeGB      = 39.5
        Tier        = "Current daily driver | 3B active + embedded MTP + vision"
        Files       = @(
            @{ FileName = "Qwen4-35B-A3B-Uncensored-AD-Q4_K_M.gguf"; Url = "https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF/resolve/main/recompute-20261205/gguf/Qwen4-35B-A3B-Uncensored-AD-Q4_K_M.gguf" }
            @{ FileName = "mmproj-Qwen4-35B-A3B-F16.gguf";           Url = "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/mmproj-F16.gguf" }
        )
        PresetBlock = @(
            "[qwen4-35b-a3b-uncensored]",
            "model = $(Join-Path $Dirs.Models 'Qwen4-35B-A3B-Uncensored-AD-Q4_K_M.gguf')",
            "mmproj = $(Join-Path $Dirs.Models 'mmproj-Qwen4-35B-A3B-F16.gguf')",
            "jinja = true",
            "fit = off",
            "fit-target = 2560",
            "n-gpu-layers = 99",
            "cpu-moe = true",
            "moe-cache-fit = true",
            "moe-cache-cpu-share = 0.0",
            "mmproj-offload = off",
            "override-tensor = per_layer_token_embd=CPU",
            "load-mode = none",
            "lazy-mode = off",
            "threads = 8",
            "threads-batch = 16",
            "cpu-mask = 0x5555",
            "cpu-strict = 1",
            "cpu-mask-batch = 0x55555555",
            "cpu-strict-batch = 1",
            "flash-attn = on",
            "ctx-size = 131072",
            "parallel = 1",
            "cache-type-k = f16",
            "cache-type-v = f16",
            "batch-size = 2048",
            "ubatch-size = 2048",
            "image-min-tokens = 256",
            "image-max-tokens = 1536",
            "temp = 1.0",
            "top-p = 0.95",
            "top-k = 20",
            "min-p = 0.0",
            "reasoning = on",
            "reasoning-preserve = true",
            "spec-type = draft-mtp",
            "spec-draft-n-max = 6",
            "spec-draft-p-min = 0.75",
            "cache-ram = 32768",
            "ctx-checkpoints = 96",
            "checkpoint-min-step = 2048",
            "sleep-idle-seconds = 600",
            "log-colors = on"
        )
    },
    [PSCustomObject]@{
        Id          = "2"
        Name        = "Gemma-4-26B-A4B-IT QAT (UD-Q4_K_XL + MTP + mmproj)"
        PresetId    = "gemma-4-26b-a4b-qat"
        SizeGB      = 15.8
        Tier        = "Fast all-rounder | MTP + vision"
        Files       = @(
            @{ FileName = "gemma-4-26B-A4B-it-qat-UD-Q4_K_XL.gguf"; Url = "https://huggingface.co/unsloth/gemma-4-26B-A4B-it-qat-GGUF/resolve/main/gemma-4-26B-A4B-it-qat-UD-Q4_K_XL.gguf" }
            @{ FileName = "mtp-gemma-4-26B-A4B-it.gguf";            Url = "https://huggingface.co/unsloth/gemma-4-26B-A4B-it-qat-GGUF/resolve/main/mtp-gemma-4-26B-A4B-it.gguf" }
            @{ FileName = "mmproj-gemma-4-26B-A4B-F16.gguf";        Url = "https://huggingface.co/unsloth/gemma-4-26B-A4B-it-qat-GGUF/resolve/main/mmproj-F16.gguf" }
        )
        PresetBlock = @(
            "[gemma-4-26b-a4b-qat]",
            "model = $(Join-Path $Dirs.Models 'gemma-4-26B-A4B-it-qat-UD-Q4_K_XL.gguf')",
            "mmproj = $(Join-Path $Dirs.Models 'mmproj-gemma-4-26B-A4B-F16.gguf')",
            "model-draft = $(Join-Path $Dirs.Models 'mtp-gemma-4-26B-A4B-it.gguf')",
            "jinja = true",
            "fit = off",
            "fit-target = 2560",
            "n-gpu-layers = 99",
            "cpu-moe = true",
            "moe-cache-fit = true",
            "moe-cache-cpu-share = 0.0",
            "mmproj-offload = off",
            "load-mode = none",
            "lazy-mode = off",
            "threads = 8",
            "threads-batch = 16",
            "cpu-mask = 0x5555",
            "cpu-strict = 1",
            "cpu-mask-batch = 0x55555555",
            "cpu-strict-batch = 1",
            "flash-attn = on",
            "ctx-size = 131072",
            "parallel = 1",
            "cache-type-k = f16",
            "cache-type-v = f16",
            "batch-size = 2048",
            "ubatch-size = 2048",
            "temp = 1.0",
            "top-p = 0.95",
            "top-k = 64",
            "min-p = 0.0",
            "reasoning = on",
            "reasoning-preserve = true",
            "spec-type = draft-mtp",
            "spec-draft-n-max = 4",
            "cache-ram = 32768",
            "ctx-checkpoints = 96",
            "checkpoint-min-step = 2048",
            "sleep-idle-seconds = 600",
            "log-colors = on"
        )
    },
    [PSCustomObject]@{
        Id          = "3"
        Name        = "Qwen3.6-35B-A3B MTP (UD-Q4_K_XL)"
        PresetId    = "qwen3.6-35b-a3b-mtp"
        SizeGB      = 22.4
        Tier        = "Lighter Qwen4 sibling (~13GB smaller, no n-gram table) + embedded MTP"
        Files       = @(
            @{ FileName = "Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf"; Url = "https://huggingface.co/unsloth/Qwen3.6-35B-A3B-MTP-GGUF/resolve/main/Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf" }
        )
        PresetBlock = @(
            "[qwen3.6-35b-a3b-mtp]",
            "model = $(Join-Path $Dirs.Models 'Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf')",
            "jinja = true",
            "fit = off",
            "fit-target = 2560",
            "n-gpu-layers = 99",
            "cpu-moe = true",
            "moe-cache-fit = true",
            "moe-cache-cpu-share = 0.0",
            "load-mode = none",
            "lazy-mode = off",
            "threads = 8",
            "threads-batch = 16",
            "cpu-mask = 0x5555",
            "cpu-strict = 1",
            "cpu-mask-batch = 0x55555555",
            "cpu-strict-batch = 1",
            "flash-attn = on",
            "ctx-size = 131072",
            "parallel = 1",
            "cache-type-k = f16",
            "cache-type-v = f16",
            "batch-size = 2048",
            "ubatch-size = 2048",
            "temp = 1.0",
            "top-p = 0.95",
            "top-k = 20",
            "min-p = 0.0",
            "reasoning = on",
            "reasoning-preserve = true",
            "spec-type = draft-mtp",
            "spec-draft-n-max = 4",
            "spec-draft-p-min = 0.75",
            "cache-ram = 32768",
            "ctx-checkpoints = 96",
            "checkpoint-min-step = 2048",
            "sleep-idle-seconds = 600",
            "log-colors = on"
        )
    }
)

Write-Host ""
foreach ($m in $ModelCatalog) {
    $primaryFile = Join-Path $Dirs.Models $m.Files[0].FileName
    $status = if (Test-Path $primaryFile) { "[Installed]" } else { "           " }
    Write-Host ("  [{0}] {1} {2,-48} ({3,4} GB) - {4}" -f $m.Id, $status, $m.Name, $m.SizeGB, $m.Tier) -ForegroundColor White
}
Write-Host "  [S] Skip downloads (sync presets.ini only for models already in $($Dirs.Models))" -ForegroundColor DarkYellow

$driveLetter = (Split-Path $Dirs.Models -Qualifier).TrimEnd(':')
$freeGB = [math]::Round((Get-PSDrive -Name $driveLetter).Free / 1GB, 1)
Write-Host "`nFree disk space on ${driveLetter}: $freeGB GB" -ForegroundColor Cyan

$choice = Read-Host "`nEnter choice(s) comma-separated (e.g. 2,3 or S) [Default: S]"
if ([string]::IsNullOrWhiteSpace($choice)) { $choice = "S" }

$tokens = $choice.ToUpper().Split(',') | ForEach-Object { $_.Trim() }
$selectedModels = if ($tokens -contains "S") { @() } else { $ModelCatalog | Where-Object { $_.Id -in $tokens } }

if ($selectedModels.Count -gt 0) {
    $totalSize = ($selectedModels | Measure-Object -Property SizeGB -Sum).Sum
    if ($totalSize -gt ($freeGB - 5)) {
        Write-Warning "Selected models require ~${totalSize} GB, and drive ${driveLetter}: has ${freeGB} GB free."
        $confirm = Read-Host "Continue anyway? (y/N)"
        if ($confirm -notmatch '^[Yy]') { exit 1 }
    }

    foreach ($m in $selectedModels) {
        Write-Host "`nDownloading $($m.Name)..." -ForegroundColor Cyan
        foreach ($f in $m.Files) {
            $destPath = Join-Path $Dirs.Models $f.FileName
            Download-FileWithResume -Url $f.Url -OutFile $destPath
        }
    }
}

# ==============================================================================
# PHASE 3: NON-DESTRUCTIVE PRESETS.INI SYNC & ROCM LAUNCH HANDOFF
# ==============================================================================
Write-Step "Phase 3/3: Syncing config\presets.ini"

if (Test-Path $PresetFile) {
    Copy-Item $PresetFile "$PresetFile.bak" -Force
    $existingText = Get-Content $PresetFile -Raw
} else {
    $existingText = ""
}

$addedCount = 0
foreach ($m in $ModelCatalog) {
    $primaryPath = Join-Path $Dirs.Models $m.Files[0].FileName
    $sectionHeader = "[$($m.PresetId)]"
    if ((Test-Path $primaryPath) -and ($existingText -notmatch [regex]::Escape($sectionHeader))) {
        $blockText = ($m.PresetBlock -join "`r`n") + "`r`n"
        $existingText = $existingText.TrimEnd() + "`r`n`r`n" + $blockText
        $addedCount++
        Write-Host "Added preset section: $sectionHeader" -ForegroundColor Green
    }
}

if ($addedCount -gt 0 -or (-not (Test-Path $PresetFile))) {
    $existingText.TrimStart() | Set-Content -Path $PresetFile -Encoding UTF8
    Write-Host "Updated: $PresetFile (backup saved to presets.ini.bak)" -ForegroundColor Green
} else {
    Write-Host "No new sections needed; existing $PresetFile left untouched." -ForegroundColor DarkGray
}

if (Test-Path $RocmScript) {
    $launchNow = Read-Host "`nLaunch llama-rocm.ps1 now? (Y/n)"
    if ([string]::IsNullOrWhiteSpace($launchNow) -or $launchNow -match '^[Yy]') {
        $launchArgs = @{
            PresetsFile = $PresetFile
            Port        = $Port
        }
        if (-not [string]::IsNullOrWhiteSpace($GpuTarget)) {
            $launchArgs.GpuTarget = $GpuTarget
        }
        if ($HasRocmBuild) {
            $launchArgs.SkipBuild = $true
        }
        & $RocmScript @launchArgs
    }
} else {
    Write-Host "`nDone. Run .\llama-rocm.ps1 -SkipBuild to start the server." -ForegroundColor Yellow
}