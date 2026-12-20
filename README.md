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

Choose one or more catalog entries, separated by commas, or press `S` (the
default) to skip downloading and only synchronize presets for models already in
the `models` directory.

The script does not overwrite existing preset sections. If it finds a new
preset, it saves `config\presets.ini.bak` before updating
`config\presets.ini`.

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
requires you to enter the architecture matching your GPU. You can provide it
up front using `-GpuTarget`, for example:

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

## Troubleshooting

- Run PowerShell from this repository so `.\llama-rocm.ps1` and
  `.\llama-cpp-launcher.ps1` resolve correctly.
- If a preset model cannot be found, use the launcher with choice `S` to
  verify that the preset files exist under `models`.
- If CMake cannot find Visual C++, install the Visual Studio C++ x64 toolset;
  the build script locates it through `vswhere.exe`.
- If Qwen4 fails to load under ROCm, test removing `moe-cache-mib=7680` from
  the preset or switch to the preset's `n-cpu-moe` option.
