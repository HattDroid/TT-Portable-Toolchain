<#
.SYNOPSIS
    Build toolchain for Table-Tennis-Rockstar-PC without the Visual Studio Installer (no WebView2).

.DESCRIPTION
    Setup : installs LLVM/Clang, CMake and Ninja (winget), downloads a portable MSVC compiler +
            Windows SDK into $ToolsDir, and writes a stand-in vcvars64.bat where the project looks
            for Visual Studio Build Tools. Records what it installed so Clean only removes that.
    Check : verifies everything the project's installer checks for.
    Clean : removes what Setup added, plus build leftovers. Keeps the built game unless -RemoveGame.

    Run from an elevated (administrator) PowerShell.

.EXAMPLE
    .\tt-toolchain.ps1 -Action Setup
    .\tt-toolchain.ps1 -Action Check
    .\tt-toolchain.ps1 -Action Clean               # remove toolchain, keep the game
    .\tt-toolchain.ps1 -Action Clean -Force        # also uninstall LLVM/CMake/Ninja even if Setup didn't install them
    .\tt-toolchain.ps1 -Action Clean -RemoveGame   # remove the whole game folder too
#>
[CmdletBinding()]
param(
    [ValidateSet('Setup', 'Check', 'Clean')][string]$Action = 'Setup',
    [switch]$Force,
    [switch]$RemoveGame
)

# ============================== CONFIGURATION ==============================
$ToolsDir      = 'T:\msvc'                                            # portable MSVC + SDK, helper Python, state file
$GameDir       = 'T:\Games\Rockstar presents Table Tennis - Recomp'   # install folder you pick in the Table Tennis installer
$WingetIds     = @('LLVM.LLVM', 'Kitware.CMake', 'Ninja-build.Ninja')
$MsvcVs        = '2022'                                               # MSVC channel; the project targets VS 2022
$KeepDownloads = $false                                               # keep the ~450 MB MSVC/SDK download cache

# The project only looks for vcvars64.bat in fixed places. This is one of them: don't change it.
$ShimFile      = Join-Path $env:ProgramFiles 'Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'

# Same official embeddable Python (and checksum) the project's own installer uses.
$PythonUrl     = 'https://www.python.org/ftp/python/3.14.8/python-3.14.8-embed-amd64.zip'
$PythonSha256  = 'A93ABE456AB01BD96D7A085B3CDB6566B3063F4241360D114142FBDB07F0A310'
$PortableMsvc  = 'https://gist.githubusercontent.com/mmozeiko/7f3162ec2988e81e56d5c4e22cde9977/raw/portable-msvc.py'
# ===========================================================================

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$MsvcOut    = Join-Path $ToolsDir 'msvc'
$SetupBat   = Join-Path $MsvcOut 'setup_x64.bat'
$PyDir      = Join-Path $ToolsDir 'python'
$Py         = Join-Path $PyDir 'python.exe'
$StateFile  = Join-Path $ToolsDir 'state.json'
$ShimMarker = 'rem tt-toolchain-shim'

function Step([string]$Message) { Write-Host "`n==> $Message" -ForegroundColor Cyan }

function Update-SessionPath {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
                [Environment]::GetEnvironmentVariable('Path', 'User')
}

function Test-WingetInstalled([string]$Id) {
    $out = winget list -e --id $Id --accept-source-agreements 2>$null | Out-String
    return ($LASTEXITCODE -eq 0 -and $out -match [regex]::Escape($Id))
}

function Read-State {
    if (Test-Path -LiteralPath $StateFile) { return Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json }
    return $null
}

function Save-State($State) {
    $State | ConvertTo-Json | Set-Content -LiteralPath $StateFile -Encoding UTF8
}

function Test-IsShim {
    # Ours if it carries the marker, or only forwards to a portable setup_x64.bat (hand-made stand-in).
    # A real Visual Studio vcvars64.bat never references setup_x64.bat.
    return (Test-Path -LiteralPath $ShimFile) -and
           ((Select-String -LiteralPath $ShimFile -SimpleMatch $ShimMarker -Quiet) -or
            (Select-String -LiteralPath $ShimFile -Pattern 'setup_x64\.bat' -Quiet))
}

# ------------------------------------------------------------------ SETUP --
function Invoke-Setup {
    New-Item $ToolsDir -ItemType Directory -Force | Out-Null
    $state = Read-State
    if (-not $state) { $state = [pscustomobject]@{ Packages = @(); Shim = $false } }

    Step 'LLVM/Clang, CMake, Ninja (winget)'
    foreach ($id in $WingetIds) {
        if (Test-WingetInstalled $id) { Write-Host "  $id already installed - left alone"; continue }
        winget install -e --id $id --silent --accept-package-agreements --accept-source-agreements | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "winget failed to install $id (exit code $LASTEXITCODE)." }
        $state.Packages = @(@($state.Packages) + $id | Select-Object -Unique)
        Save-State $state
    }
    Update-SessionPath

    Step "Helper Python (embedded, isolated in $PyDir)"
    if (Test-Path -LiteralPath $Py) {
        Write-Host '  already present'
    } else {
        $zip = Join-Path $ToolsDir 'python-embed.zip'
        Invoke-WebRequest -UseBasicParsing -Uri $PythonUrl -OutFile $zip
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $PythonSha256) {
            Remove-Item -LiteralPath $zip -Force
            throw 'The Python download failed its checksum check. It was not used.'
        }
        Expand-Archive -LiteralPath $zip -DestinationPath $PyDir -Force
        Remove-Item -LiteralPath $zip -Force
    }

    Step "Portable MSVC + Windows SDK (VS $MsvcVs channel) into $MsvcOut"
    if (Test-Path -LiteralPath $SetupBat) {
        Write-Host '  already present'
    } else {
        $script = Join-Path $ToolsDir 'portable-msvc.py'
        Invoke-WebRequest -UseBasicParsing -Uri $PortableMsvc -OutFile $script
        Push-Location $ToolsDir     # the script writes msvc\ and downloads\ into the current folder
        try {
            & $Py $script --vs $MsvcVs --accept-license | Out-Host
            if ($LASTEXITCODE -ne 0) { throw "portable-msvc.py failed (exit code $LASTEXITCODE)." }
        } finally { Pop-Location }
        if (-not (Test-Path -LiteralPath $SetupBat)) { throw "setup_x64.bat was not created in $MsvcOut." }
    }
    if (-not $KeepDownloads) {
        Remove-Item -LiteralPath (Join-Path $ToolsDir 'downloads') -Recurse -Force -ErrorAction SilentlyContinue
    }

    Step 'Stand-in vcvars64.bat'
    if ((Test-Path -LiteralPath $ShimFile) -and -not (Test-IsShim)) {
        Write-Warning "A real vcvars64.bat already exists at $ShimFile - not touching it."
    } else {
        New-Item (Split-Path $ShimFile) -ItemType Directory -Force | Out-Null
        Set-Content -LiteralPath $ShimFile -Encoding ASCII -Value @('@echo off', $ShimMarker, "call `"$SetupBat`"")
        $state.Shim = $true
        Save-State $state
        Write-Host "  $ShimFile -> $SetupBat"
    }

    if (Invoke-Check) {
        Write-Host "`nReady. Now run the Table Tennis installer:" -ForegroundColor Green
        Write-Host "  - install folder: $GameDir"
        Write-Host "  - UNTICK the box that allows downloading/installing required components"
        Write-Host "  - click Install and leave it running"
        Write-Host "Afterwards: .\tt-toolchain.ps1 -Action Clean"
    }
}

# ------------------------------------------------------------------ CHECK --
function Invoke-Check {
    $ErrorActionPreference = 'Continue'
    Step 'Checking the toolchain'
    Update-SessionPath
    $results = [ordered]@{}

    $results['Stand-in vcvars64.bat'] = Test-Path -LiteralPath $ShimFile

    $probe = Join-Path $env:TEMP 'tt-toolchain-probe.cmd'
    Set-Content -LiteralPath $probe -Encoding ASCII -Value @(
        '@echo off',
        "call `"$ShimFile`" >nul 2>&1 || exit /b 1",
        'where cl.exe >nul 2>&1 || exit /b 2',
        'where link.exe >nul 2>&1 || exit /b 3',
        'where rc.exe >nul 2>&1 || exit /b 4')
    & cmd.exe /d /c $probe
    $results['MSVC + Windows SDK environment'] = ($LASTEXITCODE -eq 0)
    Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue

    $clang = Join-Path $env:ProgramFiles 'LLVM\bin\clang++.exe'
    $clangOk = $false
    if (Test-Path -LiteralPath $clang) {
        $v = & $clang --version 2>&1 | Out-String
        $clangOk = ($v -match 'clang version (\d+)') -and ([int]$Matches[1] -ge 19) -and
                   ($v -match 'Target:\s*x86_64-pc-windows-msvc')
    }
    $results['Clang 19+ (x86_64-pc-windows-msvc)'] = $clangOk
    $results['CMake on PATH'] = [bool](Get-Command cmake -ErrorAction SilentlyContinue)
    $results['Ninja on PATH'] = [bool](Get-Command ninja -ErrorAction SilentlyContinue)
    $results['.NET Framework csc.exe'] = Test-Path -LiteralPath "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"

    $gamePy  = Join-Path $GameDir '.tools\python314\python.exe'
    $builder = Join-Path $GameDir 'project\tools\setup_build.py'
    if ((Test-Path -LiteralPath $gamePy) -and (Test-Path -LiteralPath $builder)) {
        & $gamePy $builder --check-tools | Out-Host
        $results["Project's own --check-tools"] = ($LASTEXITCODE -eq 0)
    } else {
        Write-Host "  (project check skipped: run the Table Tennis installer once with $GameDir as install folder)"
    }

    $allOk = $true
    foreach ($name in $results.Keys) {
        $ok = [bool]$results[$name]
        if (-not $ok) { $allOk = $false }
        Write-Host ('  [{0}] {1}' -f $(if ($ok) { ' OK ' } else { 'FAIL' }), $name) -ForegroundColor $(if ($ok) { 'Green' } else { 'Red' })
    }
    return $allOk
}

# ------------------------------------------------------------------ CLEAN --
function Invoke-Clean {
    $state = Read-State

    Step 'Uninstalling winget packages'
    if ($Force)      { $packages = $WingetIds }
    elseif ($state)  { $packages = @($state.Packages) }
    else {
        $packages = @()
        Write-Warning 'No setup record found, so winget packages are kept. Use -Force to uninstall them anyway.'
    }
    foreach ($id in $packages) {
        if (Test-WingetInstalled $id) {
            winget uninstall -e --id $id --silent --accept-source-agreements | Out-Host
        } else { Write-Host "  $id not installed" }
    }

    Step 'Removing the stand-in vcvars64.bat'
    if (Test-IsShim) {
        Remove-Item -LiteralPath $ShimFile -Force
        $stopAt = Join-Path $env:ProgramFiles 'Microsoft Visual Studio'
        $dir = Split-Path $ShimFile
        while ($dir.Length -ge $stopAt.Length -and (Test-Path -LiteralPath $dir) -and
               -not (Get-ChildItem -LiteralPath $dir -Force)) {
            Remove-Item -LiteralPath $dir -Force
            $dir = Split-Path $dir
        }
    } elseif (Test-Path -LiteralPath $ShimFile) {
        Write-Warning "$ShimFile is a real Visual Studio file, not ours - left alone."
    }

    Step "Removing $ToolsDir (portable MSVC, helper Python)"
    Remove-Item -LiteralPath $ToolsDir -Recurse -Force -ErrorAction SilentlyContinue

    if ($RemoveGame) {
        Step "Removing the whole game folder $GameDir"
        Remove-Item -LiteralPath $GameDir -Recurse -Force -ErrorAction SilentlyContinue
    } else {
        Step 'Removing build leftovers (keeps dist\ and the embedded Python)'
        Remove-Item -LiteralPath (Join-Path $GameDir 'build'), (Join-Path $GameDir '.tools\vs_buildtools.exe') `
                    -Recurse -Force -ErrorAction SilentlyContinue
    }

    Step 'Removing temp files'
    Remove-Item "$env:TEMP\dd_*.log", "$env:TEMP\vs_BuildTools.exe", "$env:TEMP\WinGet" `
                -Recurse -Force -ErrorAction SilentlyContinue

    Step 'Removing dead PATH entries left by the toolchain'
    $envKeys = @{ Machine = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
                  User    = 'HKCU:\Environment' }
    foreach ($scope in $envKeys.Keys) {
        $key = Get-Item -LiteralPath $envKeys[$scope]
        $raw = $key.GetValue('Path', $null, 'DoNotExpandEnvironmentNames')
        if (-not $raw) { continue }
        $kind    = $key.GetValueKind('Path')
        $entries = @($raw -split ';' | Where-Object { $_ })
        $keep    = @($entries | Where-Object {
            (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($_))) -or
            ($_ -notmatch '\\(LLVM|CMake|msvc|Python3\d*)(\\|$)')
        })
        if ($keep.Count -lt $entries.Count) {
            Set-ItemProperty -LiteralPath $envKeys[$scope] -Name Path -Value ($keep -join ';') -Type $kind
            Write-Host "  $scope PATH: removed $($entries.Count - $keep.Count) dead entr$(if ($entries.Count - $keep.Count -eq 1) {'y'} else {'ies'})"
        }
    }

    Write-Host "`nClean finished. Open a new terminal for PATH changes to apply." -ForegroundColor Green
}

# ------------------------------------------------------------------- MAIN --
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
           [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this from an elevated (administrator) PowerShell.' }
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw 'winget was not found.' }

switch ($Action) {
    'Setup' { Invoke-Setup }
    'Check' { [void](Invoke-Check) }
    'Clean' { Invoke-Clean }
}
