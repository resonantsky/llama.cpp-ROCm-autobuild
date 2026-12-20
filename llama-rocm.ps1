<#
.SYNOPSIS
    Installs ROCm 10.2.0 + PyTorch wheels for the selected GFX target (if needed),
    builds llama.cpp with HIP for that target, and launches llama-server.

.USAGE
    First run (create venv + install wheels + clone + build + start server):
        .\llama-rocm.ps1

    Subsequent server launches (skip wheel install & build):
        .\llama-rocm.ps1 -SkipBuild

    Force reinstall/verify wheels and rebuild latest llama.cpp:
        .\llama-rocm.ps1 -InstallWheels -UpdateRepo
#>

[CmdletBinding()]
param(
    [string]$BaseDir       = $PSScriptRoot,
    [string]$VenvPath,
    [string]$PresetsFile,
    [string]$GpuTarget,
    [string]$ListenHost    = "127.0.0.1",
    [int]   $Port          = 8080,

    # === WORKFLOW TOGGLES ===
    [switch]$InstallWheels,
    [switch]$SkipBuild,
    [switch]$UpdateRepo,
    [switch]$CleanBuild,
    [switch]$ListDevicesOnly
)

$ErrorActionPreference = "Stop"

$SupportedGpuTargets = @(
    "gfx1010", "gfx1011", "gfx1012",
    "gfx1030", "gfx1031", "gfx1032", "gfx1033", "gfx1034", "gfx1035", "gfx1036",
    "gfx1100", "gfx1101", "gfx1102", "gfx1103", "gfx110x",
    "gfx1150", "gfx1151", "gfx1152", "gfx1153", "gfx115x",
    "gfx12-0", "gfx1200", "gfx1201", "gfx1250",
    "gfx908", "gfx90a", "gfx942", "gfx950"
)

if (-not $PSBoundParameters.ContainsKey("VenvPath")) {
    $VenvPath = Join-Path $BaseDir "rocm-venv"
}
if (-not $PSBoundParameters.ContainsKey("PresetsFile")) {
    $PresetsFile = Join-Path $BaseDir "config\presets.ini"
}

$RepoDir  = Join-Path $BaseDir "src"
$BuildDir = Join-Path $BaseDir "build-rocm"

function Get-InstalledGpuTarget {
    param([string]$VenvDir, [string]$BuildRoot, [string[]]$ValidTargets)

    $gpuTargetFile = Join-Path $VenvDir "gpu-target.txt"
    if (Test-Path $gpuTargetFile) {
        $val = (Get-Content $gpuTargetFile -Raw).Trim().ToLowerInvariant()
        if ($ValidTargets -contains $val) { return $val }
    }

    # Fallback 1: infer from existing ROCm wheel folders in site-packages (no pip/python startup needed)
    $sitePackages = Join-Path $VenvDir "Lib\site-packages"
    if (Test-Path $sitePackages) {
        $sdkDirs = Get-ChildItem -Path $sitePackages -Directory -Filter "*_gfx*" -ErrorAction SilentlyContinue
        foreach ($d in $sdkDirs) {
            if ($d.Name -match '(gfx[0-9a-z-]+)$') {
                $candidate = $matches[1].ToLowerInvariant()
                if ($ValidTargets -contains $candidate) { return $candidate }
            }
        }
    }

    # Fallback 2: infer from existing CMakeCache.txt
    $cmakeCache = Join-Path $BuildRoot "CMakeCache.txt"
    if (Test-Path $cmakeCache) {
        $hit = Select-String -Path $cmakeCache -Pattern '^(?:GPU_TARGETS|AMDGPU_TARGETS):[^=]*=(.+)$' -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($hit) {
            $candidate = $hit.Matches[0].Groups[1].Value.Trim().ToLowerInvariant()
            if ($ValidTargets -contains $candidate) { return $candidate }
        }
    }

    return ""
}

$SavedTarget = Get-InstalledGpuTarget -VenvDir $VenvPath -BuildRoot $BuildDir -ValidTargets $SupportedGpuTargets

if ([string]::IsNullOrWhiteSpace($GpuTarget)) {
    if ($SkipBuild -and -not [string]::IsNullOrWhiteSpace($SavedTarget)) {
        $GpuTarget = $SavedTarget
    } else {
        Write-Host "Supported GFX targets from the AMD ROCm wheel repository:" -ForegroundColor Cyan
        Write-Host ($SupportedGpuTargets -join ", ")
        $prompt = if ($SavedTarget) {
            "Enter your GPU architecture [Default: $SavedTarget]"
        } else {
            "Enter your GPU architecture (for example, gfx1030)"
        }
        $inputTarget = Read-Host $prompt
        $GpuTarget = if ([string]::IsNullOrWhiteSpace($inputTarget) -and $SavedTarget) { $SavedTarget } else { $inputTarget }
    }
}
$GpuTarget = $GpuTarget.Trim().ToLowerInvariant()
if ($SupportedGpuTargets -notcontains $GpuTarget) {
    throw "Unsupported GFX target '$GpuTarget'. Choose one of: $($SupportedGpuTargets -join ', ')"
}

function Ensure-RocmVenvAndWheels {
    $venvPython    = Join-Path $VenvPath "Scripts\python.exe"
    $rocmSdkExe    = Join-Path $VenvPath "Scripts\rocm-sdk.exe"
    $gpuTargetFile = Join-Path $VenvPath "gpu-target.txt"

    if (-not (Test-Path $venvPython)) {
        Write-Host "[1/6] Creating Python venv at: $VenvPath" -ForegroundColor Cyan
        $pyExe = Get-Command python -ErrorAction SilentlyContinue |
            Where-Object { $_.Source -notlike "*\Microsoft\WindowsApps\*" } |
            Select-Object -First 1

        if ($pyExe) {
            & $pyExe.Source -m venv $VenvPath
        } elseif (Get-Command py -ErrorAction SilentlyContinue) {
            & py -3.12 -m venv $VenvPath
        } else {
            throw "No usable Python interpreter found on PATH."
        }
        if ($LASTEXITCODE -ne 0) { throw "Failed to create Python virtual environment." }
    }

    # Only treat target as changed if an existing installed target was detected and differs,
    # or if rocm-sdk.exe is missing altogether.
    $detectedTarget = Get-InstalledGpuTarget -VenvDir $VenvPath -BuildRoot $BuildDir -ValidTargets $SupportedGpuTargets
    $targetChanged  = (-not [string]::IsNullOrWhiteSpace($detectedTarget)) -and ($detectedTarget -ne $GpuTarget)

    if ($InstallWheels -or (-not (Test-Path $rocmSdkExe)) -or $targetChanged) {
        Write-Host "[2/6] Installing ROCm 10.2.0 + PyTorch wheels for $GpuTarget..." -ForegroundColor Cyan
        & $venvPython -m pip install --upgrade pip
        if ($LASTEXITCODE -ne 0) { throw "pip upgrade failed." }

        # Quote [...] specs so PowerShell does not treat brackets as glob wildcards.
        # 'devel' is included alongside 'libraries' so rocm-sdk path --cmake works for CMake builds.
        & $venvPython -m pip install `
            --index-url https://stable.repo.amd.com/rocm/whl-next/ `
            --extra-index-url https://pypi.org/simple `
            "rocm[libraries,devel,device-$GpuTarget]==10.2.0" `
            "torch[device-$GpuTarget]==2.15.0+rocm10.2.0" `
            "torchvision[device-$GpuTarget]==0.29.2+rocm10.2.0"

        if ($LASTEXITCODE -ne 0) { throw "ROCm / PyTorch wheel installation failed." }

        Write-Host "Initializing ROCm devel links (rocm-sdk init)..." -ForegroundColor Cyan
        & $rocmSdkExe init
        if ($LASTEXITCODE -ne 0) { throw "rocm-sdk init failed." }
        Set-Content -Path $gpuTargetFile -Value $GpuTarget -NoNewline
    } else {
        # Backfill gpu-target.txt if rocm-sdk.exe was already installed before this file existed
        if (-not (Test-Path $gpuTargetFile)) {
            Set-Content -Path $gpuTargetFile -Value $GpuTarget -NoNewline
        }
        Write-Host "[1-2/6] Using existing ROCm venv at: $VenvPath ($GpuTarget)" -ForegroundColor DarkCyan
    }
}

function Import-VsDevEnv {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path $vswhere)) {
        throw "vswhere.exe not found. Install Visual Studio 2022/2026 Build Tools (Desktop development with C++)."
    }

    $vsInstall = & $vswhere -latest -products * `
        -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
        -property installationPath

    if (-not $vsInstall) {
        throw "No VS C++ x64 toolset found via vswhere."
    }

    $vcvars = Join-Path $vsInstall "VC\Auxiliary\Build\vcvars64.bat"
    if (-not (Test-Path $vcvars)) {
        throw "vcvars64.bat not found at: $vcvars"
    }

    Write-Host "[4/6] Loading MSVC x64 environment from: $vsInstall" -ForegroundColor Cyan
    cmd.exe /c "`"$vcvars`" >nul 2>&1 && set" | ForEach-Object {
        if ($_ -match '^([^=]+)=(.*)$') {
            [System.Environment]::SetEnvironmentVariable($matches[1], $matches[2], "Process")
        }
    }
}

function Initialize-RocmWheelEnv {
    $rocmSdkExe = Join-Path $VenvPath "Scripts\rocm-sdk.exe"
    if (-not (Test-Path $rocmSdkExe)) {
        throw "rocm-sdk.exe not found at: $rocmSdkExe"
    }

    Write-Host "[3/6] Wiring rocm-sdk paths from: $VenvPath" -ForegroundColor Cyan
    $env:VIRTUAL_ENV = $VenvPath
    $env:PATH        = "$(Join-Path $VenvPath 'Scripts');$env:PATH"

    $rocmRoot  = (& $rocmSdkExe path --root).Trim()
    $cmakePath = (& $rocmSdkExe path --cmake).Trim()
    $binPath   = (& $rocmSdkExe path --bin).Trim()

    $llvmBin = if (Test-Path (Join-Path $rocmRoot "lib\llvm\bin\clang.exe")) {
        Join-Path $rocmRoot "lib\llvm\bin"
    } elseif (Test-Path (Join-Path $rocmRoot "llvm\bin\clang.exe")) {
        Join-Path $rocmRoot "llvm\bin"
    } else {
        throw "Could not find clang.exe inside rocm-sdk root: $rocmRoot"
    }

    $env:HIP_PATH          = $rocmRoot
    $env:HIP_PLATFORM      = "amd"
    $env:HIPCXX            = (Join-Path $llvmBin "clang++.exe")
    $env:CMAKE_PREFIX_PATH = "$cmakePath;$rocmRoot"
    $env:PATH              = "$binPath;$llvmBin;$env:PATH"

    return @{
        Root    = $rocmRoot
        LlvmBin = $llvmBin
        BinPath = $binPath
    }
}

# --- Main Flow ---
Ensure-RocmVenvAndWheels
$rocm = Initialize-RocmWheelEnv

if (-not $SkipBuild) {
    Import-VsDevEnv
    $env:PATH = "$($rocm.BinPath);$($rocm.LlvmBin);$env:PATH"

    Write-Host "[5/6] Preparing llama.cpp source in: $RepoDir" -ForegroundColor Cyan
    if (-not (Test-Path (Join-Path $RepoDir ".git"))) {
        git clone --depth 1 https://github.com/ggml-org/llama.cpp.git $RepoDir
        if ($LASTEXITCODE -ne 0) { throw "git clone failed." }
    } elseif ($UpdateRepo) {
        Push-Location $RepoDir
        try {
            git pull --ff-only
            if ($LASTEXITCODE -ne 0) { throw "git pull failed." }
        } finally {
            Pop-Location
        }
    }

    if ($CleanBuild -and (Test-Path $BuildDir)) {
        Remove-Item -Recurse -Force $BuildDir
    }

    Write-Host "[6/6] Configuring & building llama.cpp (HIP $GpuTarget)..." -ForegroundColor Cyan
    $clangC   = (Join-Path $rocm.LlvmBin "clang.exe") -replace '\\', '/'
    $clangCxx = (Join-Path $rocm.LlvmBin "clang++.exe") -replace '\\', '/'

    # GGML_HIP_ROCWMMA_FATTN stays OFF by default for universal RDNA2 (gfx1030) compatibility.
    & cmake -S $RepoDir -B $BuildDir -G Ninja `
        -DCMAKE_BUILD_TYPE=Release `
        -DGGML_HIP=ON `
        -DGGML_HIP_ROCWMMA_FATTN=OFF `
        "-DGPU_TARGETS=$GpuTarget" `
        "-DAMDGPU_TARGETS=$GpuTarget" `
        -DCMAKE_C_COMPILER="$clangC" `
        -DCMAKE_CXX_COMPILER="$clangCxx" `
        -DGGML_BACKEND_DL=OFF `
        -DGGML_NATIVE=ON `
        -DLLAMA_CURL=OFF

    if ($LASTEXITCODE -ne 0) { throw "CMake configure failed." }

    & cmake --build $BuildDir --config Release --target llama-server llama-bench
    if ($LASTEXITCODE -ne 0) { throw "CMake build failed." }
}

# Stabilizes Windows HIP execution (particularly on RDNA2 / gfx1030)
$env:GGML_CUDA_DISABLE_GRAPHS = "1"

$ServerExe = @(
    (Join-Path $BuildDir "bin\llama-server.exe"),
    (Join-Path $BuildDir "bin\Release\llama-server.exe")
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $ServerExe) {
    throw "llama-server.exe not found under $BuildDir\bin. Run without -SkipBuild first."
}

Write-Host "`nDetected devices ($ServerExe):" -ForegroundColor Cyan
& $ServerExe --list-devices

if ($ListDevicesOnly) {
    exit 0
}

if (-not (Test-Path $PresetsFile)) {
    throw "presets.ini not found at: $PresetsFile"
}

Write-Host "`nStarting llama-server (ROCm $GpuTarget) with presets: $PresetsFile" -ForegroundColor Green
Write-Host "Tip: If an older build lacks moe-cache-fit, run .\llama-rocm.ps1 -UpdateRepo or swap to static moe-cache-mib / n-cpu-moe." -ForegroundColor Yellow

& $ServerExe `
    --models-preset $PresetsFile `
    --models-max 1 `
    --host $ListenHost `
    --port $Port