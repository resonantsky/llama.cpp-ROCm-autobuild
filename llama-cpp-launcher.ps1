<#
.SYNOPSIS
    Maintains the repository folder layout, downloads curated RX 6800 (16GB) + 128GB RAM
    GGUF models (with mmproj/MTP files), appends missing sections to config\presets.ini,
    and optionally launches llama-rocm.ps1.

.PARAMETER UpdatePresets
    Retained for compatibility. Existing sections are never overwritten; missing
    catalog sections are appended to config\presets.ini.

.PARAMETER GpuTarget
    Optional GFX target passed to llama-rocm.ps1 (for example, gfx1030).

.PARAMETER UpdateBuild
    Explicitly rebuild llama.cpp through llama-rocm.ps1 when launching it.
#>

[CmdletBinding()]
param(
    [string]$BaseDir    = $PSScriptRoot,
    [string]$RocmScript = (Join-Path $PSScriptRoot "llama-rocm.ps1"),
    [string]$GpuTarget,
    [int]   $Port       = 8080,
    [switch]$UpdatePresets,
    [switch]$UpdateBuild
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
$RocmBuildDir = Join-Path $BaseDir "build-rocm"
$RocmServer   = Join-Path $BaseDir "build-rocm\bin\llama-server.exe"
$RocmServerRl = Join-Path $BaseDir "build-rocm\bin\Release\llama-server.exe"
$HasRocmBuild = (Test-Path $RocmServer) -or (Test-Path $RocmServerRl)
$HasRocmBuildState = Test-Path $RocmBuildDir

Write-Host "ROCm script : $(if (Test-Path $RocmScript) { $RocmScript } else { 'MISSING - place llama-rocm.ps1 in ' + $BaseDir })"
Write-Host "ROCm binary : $(if ($HasRocmBuild) { 'Built (build-rocm\bin\llama-server.exe)' } elseif ($HasRocmBuildState) { 'Build directory exists; preserved unless -UpdateBuild is passed' } else { 'Not built yet (llama-rocm.ps1 will build on first launch)' })"

# ==============================================================================
# PHASE 2: MODEL CATALOG & DOWNLOAD
# ==============================================================================
Write-Step "Phase 2/3: Choose Models to Download"

$ModelCatalog = @(
    [PSCustomObject]@{
        Id          = "1"
        Name        = "Qwen4-35B-A3B Uncensored (AD-Q4_K_M + mmproj)"
        PresetId    = "qwen4-35b-a3b-uncensored"
        SizeGB      = 39.5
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
        Id          = "5"
        Name        = "Gemma-4-26B-A4B-IT QAT (UD-Q4_K_XL + MTP + mmproj)"
        PresetId    = "gemma-4-26b-a4b-qat"
        SizeGB      = 15.8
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
        Id          = "2"
        Name        = "Qwen3.6-35B-A3B MTP (UD-Q4_K_XL)"
        PresetId    = "qwen3.6-35b-a3b-mtp"
        SizeGB      = 22.4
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
        Id          = "6"
        Name        = "Nemotron-Labs-Cascade-3-30B-A3B (imatrix Q4_K_M)"
        PresetId    = "nemotron-cascade-3-30b-a3b"
        SizeGB      = 19.7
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
        Id          = "7"
        Name        = "Muse-Glimmer-1.5-30B Uncensored (INT4-Q4_K)"
        PresetId    = "muse-glimmer-1.5-30b-uncensored"
        SizeGB      = 17.0 # Approx ~17 GB for 28B Q4_K (exact bytes unconfirmed via /tree/main)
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
    },
    [PSCustomObject]@{
        Id          = "4"
        Name        = "Qwen2.5-Coder-3B-Instruct (FP16) - Ask only"
        PresetId    = "qwen2.5-coder-3b-f16"
        SizeGB      = 6.2
        Files       = @(
            # Verify the exact case-sensitive remote filename on Hugging Face if downloading via curl
            # (Qwen's official GGUF repo uses lowercase *-fp16.gguf; local file saves as *-F16.gguf)
            @{ FileName = "Qwen2.5-Coder-3B-Instruct-F16.gguf"; Url = "https://huggingface.co/Qwen/Qwen2.5-Coder-3B-Instruct-GGUF/resolve/main/qwen2.5-coder-3b-instruct-fp16.gguf" }
        )
        PresetBlock = @(
            "[qwen2.5-coder-3b-f16]",
            "model = $(Join-Path $Dirs.Models 'Qwen2.5-Coder-3B-Instruct-F16.gguf')",
            "jinja = true",
            "; Dense 3B F16 (~6.2GB) + 32K F16 KV (~1.2GB) fits completely in 16GB RX 6800 VRAM",
            "fit = off",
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
            "ctx-size = 32768",
            "parallel = 1",
            "cache-type-k = f16",
            "cache-type-v = f16",
            "batch-size = 2048",
            "ubatch-size = 2048",
            "; Deterministic web-code / tool-calling sampling (raise temp to 0.7 for general chat)",
            "temp = 0.7",
            "top-p = 0.8",
            "top-k = 20",
            "min-p = 0.0",
            "repeat-penalty = 1.05",
            "cache-ram = 32768",
            "ctx-checkpoints = 96",
            "checkpoint-min-step = 2048",
            "sleep-idle-seconds = 600",
            "log-colors = on"
        )
    },
    [PSCustomObject]@{
        Id          = "3"
        Name        = "Qwen3.5-9B (Q8_0 + F16 mmproj)"
        PresetId    = "qwen3.5-9b-q8-0"
        SizeGB      = 10.5
        Files       = @(
            @{ FileName = "Qwen3.5-9B-Q8_0.gguf"; Url = "https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/main/Qwen3.5-9B-Q8_0.gguf" }
            @{ FileName = "mmproj-Qwen3.5-9B-F16.gguf"; Url = "https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/main/mmproj-F16.gguf" }
        )
        PresetBlock = @(
            "[qwen3.5-9b-q8-0]",
            "model = $(Join-Path $Dirs.Models 'Qwen3.5-9B-Q8_0.gguf')",
            "mmproj = $(Join-Path $Dirs.Models 'mmproj-Qwen3.5-9B-F16.gguf')",
            "jinja = true",
            "fit = on",
            "fit-target = 1536",
            "n-gpu-layers = 99",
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
            "ctx-size = 65536",
            "parallel = 1",
            "cache-type-k = f16",
            "cache-type-v = f16",
            "batch-size = 2048",
            "ubatch-size = 2048",
            "temp = 0.7",
            "top-p = 0.8",
            "top-k = 20",
            "min-p = 0.0",
            "reasoning = on",
            "reasoning-preserve = true",
            "cache-ram = 32768",
            "ctx-checkpoints = 96",
            "checkpoint-min-step = 2048",
            "sleep-idle-seconds = 600",
            "log-colors = on"
        )
    }
)

$ModelCatalog = @($ModelCatalog | Sort-Object { [int]$_.Id })

Write-Host ""
$numberWidth = [Math]::Max(2, "$($ModelCatalog.Count)".Length)
$statusWidth = 9
$modelNameWidth = ($ModelCatalog | ForEach-Object { $_.Name.Length } | Measure-Object -Maximum).Maximum
$sizeWidth = 8
$tableBorder = "+-{0}-+-{1}-+-{2}-+-{3}-+" -f ('-' * $numberWidth), ('-' * $statusWidth), ('-' * $modelNameWidth), ('-' * $sizeWidth)
$tableRowFormat = "| {0,-$numberWidth} | {1,-$statusWidth} | {2,-$modelNameWidth} | {3,$sizeWidth} |"
Write-Host $tableBorder -ForegroundColor DarkCyan
Write-Host ($tableRowFormat -f "#", "Status", "Model", "Size") -ForegroundColor Cyan
Write-Host $tableBorder -ForegroundColor DarkCyan
foreach ($m in $ModelCatalog) {
    $primaryFile = Join-Path $Dirs.Models $m.Files[0].FileName
    $status = if (Test-Path $primaryFile) { "Installed" } else { "" }
    $size = "{0:0.0} GB" -f $m.SizeGB
    Write-Host ($tableRowFormat -f $m.Id, $status, $m.Name, $size) -ForegroundColor White
}
Write-Host $tableBorder -ForegroundColor DarkCyan
Write-Host "  [S] Skip downloads (sync presets.ini only for models already in $($Dirs.Models))" -ForegroundColor DarkYellow

$driveLetter = (Split-Path $Dirs.Models -Qualifier).TrimEnd(':')
$freeGB = [math]::Round((Get-PSDrive -Name $driveLetter).Free / 1GB, 1)
Write-Host "`nFree disk space on ${driveLetter}: $freeGB GB" -ForegroundColor Cyan

$choice = Read-Host "`nEnter choice(s) comma-separated (e.g. 4 or 2,4 or S) [Default: S]"
if ([string]::IsNullOrWhiteSpace($choice)) { $choice = "S" }

$tokens = @($choice.ToUpper().Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($tokens -contains "S") {
    if ($tokens.Count -ne 1) {
        throw "Choose S by itself, or enter one or more model numbers."
    }
    $selectedModels = @()
} else {
    $invalidTokens = @($tokens | Where-Object { $_ -notin $ModelCatalog.Id })
    if ($invalidTokens.Count -gt 0) {
        throw "Unknown model choice(s): $($invalidTokens -join ', '). Choose from 1-$($ModelCatalog.Count), or S."
    }
    $selectedModels = @($ModelCatalog | Where-Object { $tokens -contains $_.Id })
    if ($selectedModels.Count -eq 0) {
        throw "No models were selected. Choose one or more model numbers, or S."
    }
}

if ($selectedModels.Count -gt 0) {
    Write-Host "Selected model(s): $($selectedModels.Name -join ', ')" -ForegroundColor Cyan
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
            if (-not (Test-Path -LiteralPath $destPath -PathType Leaf) -or
                (Get-Item -LiteralPath $destPath).Length -eq 0) {
                throw "Download did not produce a non-empty model file: $destPath"
            }
            Write-Host "Verified: $destPath" -ForegroundColor DarkGreen
        }
    }
}

# ==============================================================================
# PHASE 3: NON-DESTRUCTIVE PRESETS.INI SYNC & ROCM LAUNCH HANDOFF
# ==============================================================================
Write-Step "Phase 3/3: Syncing config\presets.ini"

if (Test-Path $PresetFile) {
    Copy-Item $PresetFile "$PresetFile.bak" -Force
    $existingBytes = [System.IO.File]::ReadAllBytes($PresetFile)
    $hasUtf8Bom = $existingBytes.Length -ge 3 -and
        $existingBytes[0] -eq 0xEF -and
        $existingBytes[1] -eq 0xBB -and
        $existingBytes[2] -eq 0xBF
    $existingText = Get-Content $PresetFile -Raw -Encoding UTF8
} else {
    $hasUtf8Bom = $false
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
        Write-Host "Preserved existing preset section: $sectionHeader" -ForegroundColor DarkGray
    } else {
        if ([string]::IsNullOrEmpty($existingText)) {
            $existingText = $blockText
        } else {
            if (-not $existingText.EndsWith("`n")) { $existingText += "`r`n" }
            if (-not $existingText.EndsWith("`n`n")) { $existingText += "`r`n" }
            $existingText += $blockText
        }
        $changedCount++
        Write-Host "Added preset section: $sectionHeader" -ForegroundColor Green
    }
}

if ($changedCount -gt 0 -or $hasUtf8Bom -or (-not (Test-Path $PresetFile))) {
    [System.IO.File]::WriteAllText(
        $PresetFile,
        $existingText,
        [System.Text.UTF8Encoding]::new($false)
    )
    if (Test-Path "$PresetFile.bak") {
        Write-Host "Saved: $PresetFile (backup saved to presets.ini.bak)" -ForegroundColor Green
    } else {
        Write-Host "Saved: $PresetFile" -ForegroundColor Green
    }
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
        if ($UpdateBuild) {
            $launchArgs.UpdateBuild = $true
        } elseif ($HasRocmBuildState) {
            $launchArgs.SkipBuild = $true
        }
        & $RocmScript @launchArgs
    }
} else {
    Write-Host "`nDone. Run .\llama-rocm.ps1 to start the server; use -UpdateBuild only to rebuild." -ForegroundColor Yellow
}