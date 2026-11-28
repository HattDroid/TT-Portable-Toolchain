# tt-toolchain

Builds [Table-Tennis-Rockstar-PC](https://github.com/davidptrssvea/Table-Tennis-Rockstar-PC) without Visual Studio.

The project's installer wants **Visual Studio Build Tools 2022**, and the Visual Studio Installer refuses to run if Group Policy blocks **WebView2**. `tt-toolchain.ps1` gives the project everything it checks for, so its installer never starts the Visual Studio Installer:

- Microsoft's C++ compiler, headers and libraries plus the Windows SDK, downloaded as plain files into a folder
- LLVM/Clang, CMake and Ninja
- a small stand-in `vcvars64.bat` placed where the project looks for Visual Studio

No WebView2, no Visual Studio Installer. `Clean` removes everything again.

## Requirements

- Windows 10/11 x64
- winget (App Installer)
- An **administrator** PowerShell
- About 5 GB free on `C:` for the toolchain, plus several GB for the game build

## Quick start

```powershell
Unblock-File .\tt-toolchain.ps1          # only if Windows blocks the downloaded script
.\tt-toolchain.ps1 -Action Setup
```

Setup ends with a checklist. When every line says `OK`:

1. Run the Table Tennis installer.
2. Choose the same install folder as `$GameDir` (see Configuration).
3. **Untick** "Allow downloading and installing required components". If anything is still missing, the installer then stops with an error instead of starting the Visual Studio Installer.
4. Click **Install** and leave it running.

After the game is built:

```powershell
.\tt-toolchain.ps1 -Action Clean
```

The game keeps working. You only need the toolchain again to rebuild it for a project update.

## Commands

| Command | What it does |
|---|---|
| `-Action Setup` | Installs whatever is missing, then runs the check. |
| `-Action Check` | Checks only, and changes nothing. |
| `-Action Clean` | Removes what Setup added, plus build leftovers. Keeps the game. |
| `-Action Clean -Force` | Also uninstalls LLVM, CMake and Ninja, even if Setup didn't install them (e.g. you installed them by hand earlier). |
| `-Action Clean -RemoveGame` | Also deletes the whole game folder. |

## Configuration

The variables at the top of the script:

| Variable | Default | Meaning |
|---|---|---|
| `$ToolsDir` | `T:\msvc` | Portable compiler + Windows SDK, helper Python, and `state.json` |
| `$GameDir` | `T:\Games\Rockstar presents Table Tennis - Recomp` | Install folder you choose in the Table Tennis installer |
| `$WingetIds` | LLVM, CMake, Ninja | Packages installed with winget |
| `$MsvcVs` | `2022` | MSVC version line; the project targets VS 2022 |
| `$KeepDownloads` | `$false` | Keep the ~450 MB compiler/SDK download cache |
| `$ShimFile` | `C:\Program Files\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat` | **Don't change.** It's one of the fixed places the project checks. |

## What Setup does

1. **LLVM/Clang, CMake, Ninja** via winget. Packages that are already installed are left alone, and only the ones Setup installs itself are recorded in `state.json`.
2. **Helper Python.** It downloads the official embeddable Python 3.14.8 (the same build and SHA-256 the project's own installer uses) into `$ToolsDir\python`. It's only used to run the next step, and installs nothing system-wide.
3. **Compiler and Windows SDK.** It runs [portable-msvc.py](https://gist.github.com/mmozeiko/7f3162ec2988e81e56d5c4e22cde9977), which downloads Microsoft's compiler, headers, libraries and the Windows SDK as plain files into `$ToolsDir\msvc` and checks them against Microsoft's own manifest. You accept the Visual Studio license as part of this step.
4. **Stand-in `vcvars64.bat`.** It writes `$ShimFile`, which just calls `$ToolsDir\msvc\setup_x64.bat`. It won't overwrite a real Visual Studio `vcvars64.bat`.
5. **Check** (same as `-Action Check`):
   - the stand-in `vcvars64.bat` exists
   - the compiler environment loads, and `cl`, `link` and `rc` are found
   - Clang 19+ targeting `x86_64-pc-windows-msvc` is in `C:\Program Files\LLVM\bin`
   - `cmake` and `ninja` are on PATH
   - the .NET Framework `csc.exe` that ships with Windows exists
   - the project's own `setup_build.py --check-tools` passes. This line only appears once the installer has run once with `$GameDir` as its install folder.

## What Clean removes

- LLVM/CMake/Ninja: only the ones Setup installed (all of them with `-Force`)
- The stand-in `vcvars64.bat` and any folders left empty above it. It only removes the file if it's the stand-in, never a real Visual Studio one.
- `$ToolsDir`: the compiler/SDK, helper Python and `state.json`
- `$GameDir\build` and `$GameDir\.tools\vs_buildtools.exe`, or the whole `$GameDir` with `-RemoveGame`
- Visual Studio setup logs and downloads in `%TEMP%`, and the winget cache
- PATH entries that point to deleted LLVM/CMake/MSVC/Python folders. Other PATH entries are left alone.

It keeps the built game (`$GameDir\dist`), the game's embedded Python in `$GameDir\.tools\python314` (its updater uses it), your ISO, and the Visual C++ Redistributables.

## Troubleshooting

- **"Run this from an elevated (administrator) PowerShell."** Right-click PowerShell and choose *Run as administrator*.
- **`cmake` or `ninja` shows FAIL right after Setup.** Open a new PowerShell window so it picks up the updated PATH, then run `-Action Check` again.
- **"A real vcvars64.bat already exists".** You already have Visual Studio Build Tools 2022, so the stand-in isn't needed and isn't written.
- **portable-msvc.py fails.** Usually a network or proxy issue. Run Setup again; finished steps are skipped.
- **The project's check fails but everything else is OK.** Make sure `$GameDir` matches the folder you chose in the installer, and look at the error the project's check printed.

## Files

| Path | Created by | Removed by Clean |
|---|---|---|
| `$ToolsDir\msvc\` | Setup | yes |
| `$ToolsDir\python\` | Setup | yes |
| `$ToolsDir\state.json` | Setup | yes |
| `$ShimFile` | Setup | yes (only if it's the stand-in) |
| LLVM / CMake / Ninja | Setup (winget) | yes, if Setup installed them, or with `-Force` |
| `$GameDir\build\` | Table Tennis installer | yes |
| `$GameDir\dist\` | Table Tennis installer | only with `-RemoveGame` |
