# llama.cpp ROCm autobuild

PowerShell scripts for building and launching `llama.cpp` on AMD GPUs, plus a
launcher that downloads compatible GGUF models and maintains the server preset
file. The build script asks for the target architecture at run time.

## Requirements

- Windows
- AMD GPU with an architecture supported by the [ROCm wheel repository](https://stable.repo.amd.com/rocm/whl-next/).
  The build script asks for your GPU's GFX target and applies it to both wheel
  selection and the llama.cpp build.
- Python 3.12 available as `python` or `py`
- Git
- CMake and Ninja
- Visual Studio 2022/2026 Build Tools with the **Desktop development with C++**
  workload
- Internet access for Hugging Face and the ROCm/PyTorch wheel repositories

By default, the scripts use the folder containing the cloned repository as the
installation root:

```text
<repository-folder>\
  llama-rocm.ps1
  llama-cpp-launcher.ps1
  src\
  build-rocm\
  rocm-venv\
  models\
  config\presets.ini
```

The launcher and build script both default to this folder, so no drive-specific
path edits are needed. The Python virtual environment is created in
`rocm-venv` under the installation root.

## 1. Download models and create presets

The model launcher creates the folder layout, downloads selected models, appends
their preset sections to `config\presets.ini`, and can launch the ROCm server
script.

Open PowerShell in this repository and run:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\llama-cpp-launcher.ps1
```

Current curated catalog entries:

1. `Qwen4-35B-A3B Uncensored (AD-Q4_K_M + mmproj)` — `39.5 GB`
2. `Gemma-4-26B-A4B-IT QAT (UD-Q4_K_XL + MTP + mmproj)` — `15.8 GB`
3. `Qwen3.6-35B-A3B MTP (UD-Q4_K_XL)` — `22.4 GB`
4. `Nemotron-Labs-Cascade-3-30B-A3B (imatrix Q4_K_M)` — `19.7 GB`

Choose one or more catalog entries, separated by commas, or press `S` (the
default) to skip downloading and only synchronize presets for models already in
the `models` directory.

The script does not overwrite existing preset sections unless `-UpdatePresets`
is passed. Whenever `config\presets.ini` is modified, it saves
`config\presets.ini.bak` first.

To use a custom base directory or port:

```powershell
.\llama-cpp-launcher.ps1 `
  -BaseDir "D:\llama.cpp" `
  -RocmScript "D:\llama.cpp\llama-rocm.ps1" `
  -Port 8080
```

The launcher uses the repository folder and port `8080` by default. When you
accept the launch prompt, it calls `llama-rocm.ps1` with `-SkipBuild` if
`llama-server.exe` already exists; otherwise it performs the complete build.
The ROCm script displays valid GFX targets from the wheel repository and
requires you to enter the architecture matching your GPU (subsequent `-SkipBuild`
runs automatically reuse the target saved in `rocm-venv\gpu-target.txt`). You
can provide it up front using `-GpuTarget`, for example:

```powershell
.\llama-cpp-launcher.ps1 -GpuTarget gfx1030
```

## 2. Build and start the server

Run the build script directly for a first-time setup:

```powershell
.\llama-rocm.ps1
```

This creates `rocm-venv` under the repository folder if needed, installs ROCm
and PyTorch wheels for the selected GFX target:

- ROCm 10.2.0 libraries
- PyTorch 2.15.0 for ROCm 10.2.0
- torchvision 0.29.2 for ROCm 10.2.0

It also clones `llama.cpp`, configures a HIP build for the selected GFX target,
builds `llama-server` and `llama-bench`, and starts the server using
`config\presets.ini` under the repository folder.

Example with custom paths and listen settings:

```powershell
.\llama-rocm.ps1 `
  -BaseDir "D:\llama.cpp" `
  -VenvPath "D:\rocm-venv" `
  -PresetsFile "D:\llama.cpp\config\presets.ini" `
  -GpuTarget gfx1030 `
  -ListenHost "127.0.0.1" `
  -Port 8080
```

The default listen host is `127.0.0.1`, and the default port is `8080`.

## Common build options

Start an existing build without rebuilding:

```powershell
.\llama-rocm.ps1 -SkipBuild
```

Force wheel installation or verification and update the cloned repository:

```powershell
.\llama-rocm.ps1 -InstallWheels -UpdateRepo
```

Update and rebuild everything, deleting the previous `build-rocm` directory:

```powershell
.\llama-rocm.ps1 -UpdateRepo -CleanBuild
```

List detected devices without starting the server:

```powershell
.\llama-rocm.ps1 -SkipBuild -ListDevicesOnly
```

You can combine these switches with the path parameters. `-SkipBuild` requires
a previously built `llama-server.exe` under `build-rocm\bin`.