<#
.SYNOPSIS
  verify-model.ps1 - report whether a model pack file matches what you expect.
.DESCRIPTION
  Checks, each reported explicitly (never an invented PASS):
    - file exists (NOT FOUND -> exit 1)
    - actual size in bytes
    - calculated SHA-256 (Get-FileHash)
  Comparison lines (MATCH / MISMATCH) appear ONLY for expectations you passed:
  with no -ExpectedSha/-ExpectedSize the script still prints the calculated
  values but states that nothing was compared, and exits 0 if the file exists.
  Exit codes: 0 = no mismatch among the checks requested; 1 = missing file or
  any MISMATCH; 2 = usage error.
.EXAMPLE
  .\scripts\verify-model.ps1 -Path "D:\LLM\models\Swift-Qwen4-35B-A3B-NVFP4.basalt"
  .\scripts\verify-model.ps1 -Path .\models\Swift-Qwen4-35B-A3B-NVFP4.basalt -ExpectedSize 34330883482
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Path,
    [string]$ExpectedSha = "",
    [long]$ExpectedSize = -1
)
$ErrorActionPreference = "Continue"
$fail = 0
$compared = 0

if ([string]::IsNullOrWhiteSpace($Path)) {
    Write-Host "usage: verify-model.ps1 -Path <file> [-ExpectedSha <hex64>] [-ExpectedSize <bytes>]"
    exit 2
}

# resolve without requiring the file to exist (that is check #1)
try {
    $full = [System.IO.Path]::GetFullPath($Path)
} catch {
    Write-Host "VERIFY: NOT FOUND - cannot resolve path '$Path' ($($_.Exception.Message))"
    exit 1
}

Write-Host "verify-model: $full"

if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
    Write-Host "exists      : NOT FOUND"
    Write-Host "VERIFY: FAILED - file missing (download it; see GPU_BENCHMARKS.md)"
    exit 1
}
Write-Host "exists      : FOUND"

$item = Get-Item -LiteralPath $full -Force
$size = [long]$item.Length
Write-Host "size        : $size bytes ($([math]::Round($size / 1GB, 2)) GiB)"

Write-Host "sha256      : calculating (large files take minutes)..."
try {
    $sha = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLowerInvariant()
} catch {
    Write-Host "sha256      : UNAVAILABLE - $($_.Exception.Message)"
    Write-Host "VERIFY: FAILED - could not hash the file"
    exit 1
}
Write-Host "sha256      : $sha"

if ($ExpectedSize -ge 0) {
    $compared++
    if ($size -eq $ExpectedSize) {
        Write-Host "size check  : MATCH (expected $ExpectedSize)"
    } else {
        Write-Host "size check  : MISMATCH (expected $ExpectedSize, actual $size)"
        $fail++
    }
} else {
    Write-Host "size check  : NOT COMPARED (no -ExpectedSize given)"
}

if (-not [string]::IsNullOrWhiteSpace($ExpectedSha)) {
    $compared++
    $exp = $ExpectedSha.Trim().ToLowerInvariant()
    if ($sha -eq $exp) {
        Write-Host "sha check   : MATCH"
    } else {
        Write-Host "sha check   : MISMATCH (expected $exp)"
        $fail++
    }
} else {
    Write-Host "sha check   : NOT COMPARED (no -ExpectedSha given; SHA verification resumes after download)"
}

if ($compared -eq 0) {
    Write-Host "VERIFY: FILE PRESENT - 0 expectations provided, nothing compared (values above are informational)"
} elseif ($fail -eq 0) {
    Write-Host "VERIFY: MATCH - all $compared provided expectation(s) satisfied"
} else {
    Write-Host "VERIFY: FAILED - $fail of $compared expectation(s) mismatched"
    exit 1
}
exit 0
