<#
windows-release-build.ps1 - toolchain check (default) and optional build for the
RTX 5070 host. PowerShell 7.

Safety rules (mission Part A):
  - check-only by default; -Build runs the cmake workflow build explicitly;
  - logs go to -LogDir, which must be OUTSIDE the repo tree (refused otherwise);
  - no installs, no writes to Windows settings/registry/PATH/env/pagefile;
  - never starts or stops a server, never stops or kills any process;
  - every native command's exit code is printed immediately after it runs;
  - external-tool details are UNVERIFIED by agent and resolved at runtime.

Usage:
  pwsh -File scripts/windows-release-build.ps1 -LogDir <LOG_DIR>
  pwsh -File scripts/windows-release-build.ps1 -LogDir <LOG_DIR> -CudaDir <CUDA_DIR> -Build
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LogDir,                       # <LOG_DIR> - must live OUTSIDE the repo tree
    [string]$CudaDir,                      # <CUDA_DIR> - optional; falls back to CUDA_PATH, then PATH
    [string]$ModelPath,                    # optional pack path: existence check only, never hashed here
    [string]$Preset = "qwen4-5070",        # workflow preset from CMakePresets.json (the fork's qwen4exp one)
    [switch]$Build                         # absent = check-only
)
$ErrorActionPreference = "Continue"

$repo = Split-Path -Parent $PSScriptRoot
$repoFull = [IO.Path]::GetFullPath($repo)
try {
    $logFull = [IO.Path]::GetFullPath($LogDir)
} catch {
    Write-Host "REFUSE: -LogDir is not a valid path: $LogDir"
    exit 2
}
if ($logFull.StartsWith($repoFull, [StringComparison]::OrdinalIgnoreCase)) {
    Write-Host "REFUSE: -LogDir must be outside the repo tree ($repoFull); got $logFull"
    exit 2
}
New-Item -ItemType Directory -Force -Path $logFull | Out-Null
Write-Host "repo   : $repoFull"
Write-Host "logdir : $logFull"
Write-Host "mode   : $(if ($Build) { 'BUILD (-Build given)' } else { 'CHECK-ONLY (default; pass -Build to build)' })"

# Run one native command, print its exit code immediately, show a bounded excerpt.
function Invoke-Native {
    param([string]$Label, [string]$FilePath, [string[]]$ArgumentList = @())
    if (-not (Get-Command $FilePath -ErrorAction SilentlyContinue)) {
        Write-Host ("[{0}] exit=NOT RUN (command not found: {1})" -f $Label, $FilePath)
        return @{ Code = $null; Output = "" }
    }
    $out = & $FilePath @ArgumentList 2>&1 | Out-String
    $code = $LASTEXITCODE                      # read immediately, in the same command
    Write-Host ("[{0}] exit={1}" -f $Label, $code)
    ($out -split "`r?`n") | Where-Object { $_ -ne "" } | Select-Object -First 8 |
        ForEach-Object { Write-Host ("    " + $_) }
    return @{ Code = $code; Output = $out }
}

Write-Host ""
Write-Host "== PowerShell =="
Write-Host ("[powershell] version={0} (PowerShell 7 required on the owner's PC)" -f $PSVersionTable.PSVersion)
if ($PSVersionTable.PSVersion.Major -lt 7) {
    Write-Host "WARN: this script targets PowerShell 7; you are on an older major version."
}

Write-Host ""
Write-Host "== Toolchain =="
$cmake = Invoke-Native "cmake --version" "cmake" @("--version")
$ninja = Invoke-Native "ninja --version" "ninja" @("--version")

$vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
if (Test-Path $vswhere) {
    $msvc = Invoke-Native "vswhere" $vswhere @("-latest", "-products", "*", "-property", "displayName")
} else {
    Write-Host "[vswhere] exit=NOT RUN (not found: $vswhere)"
    $msvc = @{ Code = $null }
}

# nvcc: -CudaDir, then CUDA_PATH, then PATH - the source used is printed (no assumption).
$nvccPath = $null; $nvccSource = "PATH"
if ($CudaDir) {
    $cand = Join-Path $CudaDir "bin\nvcc.exe"
    if (Test-Path $cand) { $nvccPath = $cand; $nvccSource = "-CudaDir" }
}
if (-not $nvccPath -and $env:CUDA_PATH) {
    $cand = Join-Path $env:CUDA_PATH "bin\nvcc.exe"
    if (Test-Path $cand) { $nvccPath = $cand; $nvccSource = "CUDA_PATH" }
}
if (-not $nvccPath) { $nvccPath = "nvcc" }
$nvcc = Invoke-Native "nvcc --version (source: $nvccSource)" $nvccPath @("--version")

Write-Host ""
Write-Host "== Repository =="
$presets = Join-Path $repo "CMakePresets.json"
$winPreset = Join-Path $repo "cmake\presets\Windows.json"
$benchBat = Join-Path $repo "scripts\bench-5070.bat"
foreach ($f in @($presets, $winPreset, $benchBat)) {
    Write-Host ("[file] {0} : {1}" -f $f, $(if (Test-Path $f) { "EXISTS" } else { "NOT FOUND" }))
}
if ($ModelPath) {
    Write-Host ("[model] {0} : {1} (existence only; hash verification is verify-model.ps1 / R3)" -f `
        $ModelPath, $(if (Test-Path $ModelPath) { "EXISTS" } else { "NOT FOUND" }))
} else {
    Write-Host "[model] not checked (no -ModelPath given)"
}

$missing = @()
if ($cmake.Code -ne 0) { $missing += "cmake" }
if ($ninja.Code -ne 0) { $missing += "ninja" }
if ($msvc.Code -ne 0) { $missing += "MSVC/vswhere" }
if ($nvcc.Code -ne 0) { $missing += "nvcc" }
if ($missing.Count -gt 0) {
    Write-Host ("CHECK RESULT: MISSING or failing -> {0}" -f ($missing -join ", "))
} else {
    Write-Host "CHECK RESULT: toolchain present (exit codes above)"
}

if (-not $Build) {
    Write-Host ""
    Write-Host "Check-only mode done (no build run; pass -Build to configure and build)."
    exit $(if ($missing.Count -gt 0) { 1 } else { 0 })
}

Write-Host ""
Write-Host "== Build (-Build) =="
$workflow = Join-Path $logFull ("build-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
Write-Host "cmake --workflow --preset $Preset   (log: $workflow)"
if (-not (Get-Command cmake -ErrorAction SilentlyContinue)) {
    Write-Host "[cmake --workflow] exit=NOT RUN (cmake not found)"
    exit 1
}
& cmake --workflow --preset $Preset 2>&1 | Tee-Object -FilePath $workflow
$code = $LASTEXITCODE                          # read immediately, in the same command
Write-Host ("[cmake --workflow --preset {0}] exit={1}" -f $Preset, $code)
exit $code
