<#
.SYNOPSIS
    Maintains the repository folder layout, downloads curated RX 6800 (16GB) + 128GB RAM
    GGUF models (with mmproj/MTP files), appends missing sections to config\presets.ini,
    and optionally launches llama-rocm.ps1.

.PARAMETER UpdatePresets
    When passed, refreshes existing matching preset sections in config\presets.ini
    from the catalog (a .bak backup is always saved first).

.PARAMETER GpuTarget
    Optional GFX target passed to llama-rocm.ps1 (for example, gfx1030).
#>

[CmdletBinding()]
param(
    [string]$BaseDir    = $PSScriptRoot,
    [string]$RocmScript = (Join-Path $PSScriptRoot "llama-rocm.ps1"),
    [string]$GpuTarget,
    [int]   $Port       = 8080,
    [switch]$UpdatePresets
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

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
Write-Step "Phase 1/3: Maintaining $BaseDir Folder Structure"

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
# PHASE 2: MODEL CATALOG & DOWNLOAD (RX 6800 gfx1030 16GB ROCm + 128GB RAM)
# ==============================================================================
Write-Step "Phase 2/3: Choose Models to Download (RX 6800 16GB ROCm + 128GB RAM)"

$ModelCatalog = @(
    [PSCustomObject]@{
        Id          = "1"
        Name        = "Qwen4-35B-A3B Uncensored (AD-Q4_K_M + mmproj)"
        PresetId    = "qwen4-35b-a3b-uncensored"
        SizeGB      = 39.5
        Tier        = "Daily driver | 3B active + embedded MTP + GPU vision"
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
            "fit-target = 3072",
            "n-gpu-layers = 99",
            "cpu-moe = true",
            "; moe-cache-fit = true",
            "moe-cache-mib = 5376",
            "moe-cache-cpu-share = 0.0",
            "mmproj-offload = on",
            "override-tensor = per_layer_token_embd=CPU",
            "load-mode = none",
            "lazy-mode = off",
            "threads = 6",
            "threads-batch = 12",
            "cpu-mask = 0x1555",
            "cpu-strict = 1",
            "cpu-mask-batch = 0x55555555",
            "cpu-strict-batch = 0",
            "flash-attn = on",
            "ctx-size = 65536",
            "parallel = 1",
            "cache-type-k = f16",
            "cache-type-v = f16",
            "batch-size = 2048",
            "ubatch-size = 2048",
            "image-min-tokens = 1024",
            "image-max-tokens = 2048",
            "temp = 0.7",
            "top-p = 0.95",
            "top-k = 20",
            "min-p = 0.0",
            "presence-penalty = 1.0",
            "repeat-penalty = 1.0",
            "reasoning = on",
            "reasoning-preserve = true",
            "spec-type = draft-mtp",
            "spec-draft-n-max = 2",
            "spec-draft-p-min = 0.0",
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
        Tier        = "Fastest all-rounder | Fits nearly all in 16GB VRAM + MTP + GPU vision"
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
            "fit-target = 1536",
            "n-gpu-layers = 99",
            "moe-cache-fit = true",
            "moe-cache-cpu-share = 0.0",
            "mmproj-offload = on",
            "load-mode = none",
            "lazy-mode = off",
            "threads = 8",
            "threads-batch = 12",
            "cpu-mask = 0x5555",
            "cpu-strict = 1",
            "cpu-mask-batch = 0x55555555",
            "cpu-strict-batch = 0",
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
            "fit-target = 1536",
            "n-gpu-layers = 99",
            "moe-cache-fit = true",
            "moe-cache-cpu-share = 0.0",
            "load-mode = none",
            "lazy-mode = off",
            "threads = 8",
            "threads-batch = 12",
            "cpu-mask = 0x5555",
            "cpu-strict = 1",
            "cpu-mask-batch = 0x55555555",
            "cpu-strict-batch = 0",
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
            "spec-draft-p-min = 0.25",
            "cache-ram = 32768",
            "ctx-checkpoints = 96",
            "checkpoint-min-step = 2048",
            "sleep-idle-seconds = 600",
            "log-colors = on"
        )
    },
    [PSCustomObject]@{
        Id          = "4"
        Name        = "Nemotron-Labs-Cascade-3-30B-A3B (imatrix Q4_K_M)"
        PresetId    = "nemotron-cascade-3-30b-a3b"
        SizeGB      = 19.7
        Tier        = "Mamba-2 + MoE (3.5B active) | Majority fits in 16GB gfx1030 VRAM + tiny KV"
        Files       = @(
            @{ FileName = "Nemotron-Labs-Cascade-3-30B-A3B-Q4_K_M.gguf"; Url = "https://huggingface.co/AesSedai/Nemotron-Labs-Cascade-3-30B-A3B-GGUF/resolve/main/Nemotron-Labs-Cascade-3-30B-A3B-Q4_K_M.gguf" }
        )
        PresetBlock = @(
            "[nemotron-cascade-3-30b-a3b]",
            "model = $(Join-Path $Dirs.Models 'Nemotron-Labs-Cascade-3-30B-A3B-Q4_K_M.gguf')",
            "jinja = true",
            "fit = off",
            "fit-target = 1536",
            "n-gpu-layers = 99",
            "; Leave cpu-moe unset so moe-cache-fit places ~60%+ of MoE layers in 16GB gfx1030 VRAM",
            "; and fills remaining headroom with hot-expert cache (faster prefill + decode).",
            "moe-cache-fit = true",
            "moe-cache-cpu-share = 0.0",
            "load-mode = none",
            "lazy-mode = off",
            "threads = 8",
            "threads-batch = 12",
            "cpu-mask = 0x5555",
            "cpu-strict = 1",
            "cpu-mask-batch = 0x55555555",
            "cpu-strict-batch = 0",
            "flash-attn = on",
            "ctx-size = 131072",
            "parallel = 1",
            "cache-type-k = f16",
            "cache-type-v = f16",
            "batch-size = 2048",
            "ubatch-size = 2048",
            "; NVIDIA Cascade-3 recommended sampling (reasoning + general)",
            "temp = 1.0",
            "top-p = 1.0",
            "top-k = 0",
            "min-p = 0.0",
            "reasoning = on",
            "reasoning-preserve = true",
            "; Hybrid Mamba-2 recurrent checkpoints",
            "cache-ram = 32768",
            "ctx-checkpoints = 96",
            "checkpoint-min-step = 2048",
            "sleep-idle-seconds = 600",
            "log-colors = on"
        )
    },
    [PSCustomObject]@{
        Id          = "5"
        Name        = "Muse-Glimmer-1.5-30B Uncensored (INT4-Q4_K, text-only)"
        PresetId    = "muse-glimmer-1.5-30b-uncensored"
        SizeGB      = 17.0 # Approx ~17 GB for 28B Q4_K (exact bytes unconfirmed via /tree/main)
        Tier        = "Dense 28B abliterated | Auto-fit max layers in 16GB VRAM + RAM spill + tiny SWA KV"
        Files       = @(
            # SHA-256: 24ae7b3e9eee2b13932d996ede469c20011618a8e29ca7e631757fc34ea0c3e7
            @{ FileName = "Muse-Glimmer-1.5-30B-INT4-Q4_K-uncensored.gguf"; Url = "https://huggingface.co/joaoalvarenga/Muse-Glimmer-1.5-30B-GGUF-uncensored/resolve/main/Muse-Glimmer-1.5-30B-INT4-Q4_K-uncensored.gguf" }
        )
        PresetBlock = @(
            "[muse-glimmer-1.5-30b-uncensored]",
            "model = $(Join-Path $Dirs.Models 'Muse-Glimmer-1.5-30B-INT4-Q4_K-uncensored.gguf')",
            "jinja = true",
            "; Dense 28B (52 layers, no mmproj/DFlash in this repo): fit=on packs max layers into 16GB RX 6800",
            "; leaving 1536 MiB headroom and spilling remaining layers into 128GB RAM.",
            "fit = on",
            "fit-target = 1536",
            "n-gpu-layers = 99",
            "load-mode = none",
            "lazy-mode = off",
            "threads = 8",
            "threads-batch = 12",
            "cpu-mask = 0x5555",
            "cpu-strict = 1",
            "cpu-mask-batch = 0x55555555",
            "cpu-strict-batch = 0",
            "flash-attn = on",
            "; 39 SWA-2048 local layers + 13 global layers with 2 KV heads -> 64K f16 KV cache is <1GB",
            "ctx-size = 65536",
            "parallel = 1",
            "cache-type-k = f16",
            "cache-type-v = f16",
            "batch-size = 2048",
            "ubatch-size = 2048",
            "; Meta Muse Glimmer 1.5 recommended sampling + to=self / to=user reasoning channels",
            "temp = 1.0",
            "top-p = 0.95",
            "top-k = 64",
            "min-p = 0.0",
            "reasoning = on",
            "reasoning-preserve = true",
            "; Uncomment for shorter/faster responses (recommended by repo card for short chats):",
            "; chat-template-kwargs = {`"reasoning_effort`":`"low`"}",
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

$choice = Read-Host "`nEnter choice(s) comma-separated (e.g. 4 or 2,4 or S) [Default: S]"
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

$changedCount = 0
foreach ($m in $ModelCatalog) {
    $allFilesExist = @($m.Files | Where-Object {
        Test-Path (Join-Path $Dirs.Models $_.FileName)
    }).Count -eq $m.Files.Count
    $sectionHeader = "[$($m.PresetId)]"
    $blockText     = ($m.PresetBlock -join "`r`n") + "`r`n"

    if (-not $allFilesExist) { continue }

    $sectionPattern = "(?ms)^$([regex]::Escape($sectionHeader))\r?\n.*?(?=^\[|\z)"
    if ($existingText -match $sectionPattern) {
        if ($UpdatePresets) {
            $replacement = { param($match) return ($blockText + "`r`n") }
            $existingText = [regex]::Replace($existingText, $sectionPattern, $replacement)
            $changedCount++
            Write-Host "Updated preset section: $sectionHeader" -ForegroundColor Yellow
        }
    } else {
        $existingText = $existingText.TrimEnd() + "`r`n`r`n" + $blockText
        $changedCount++
        Write-Host "Added preset section: $sectionHeader" -ForegroundColor Green
    }
}

if ($changedCount -gt 0 -or (-not (Test-Path $PresetFile))) {
    $existingText.TrimStart() | Set-Content -Path $PresetFile -Encoding UTF8
    if (Test-Path "$PresetFile.bak") {
        Write-Host "Saved: $PresetFile (backup saved to presets.ini.bak)" -ForegroundColor Green
    } else {
        Write-Host "Saved: $PresetFile" -ForegroundColor Green
    }
} else {
    Write-Host "No new sections needed; existing $PresetFile left untouched (pass -UpdatePresets to overwrite)." -ForegroundColor DarkGray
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
            & $RocmScript @launchArgs -SkipBuild
        } else {
            & $RocmScript @launchArgs
        }
    }
} else {
    Write-Host "`nDone. Run .\llama-rocm.ps1 -SkipBuild to start the server." -ForegroundColor Yellow
}