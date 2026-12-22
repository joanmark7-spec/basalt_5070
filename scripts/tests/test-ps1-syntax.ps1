<#
  test-ps1-syntax.ps1 - parse every changed PowerShell file with the real
  PowerShell AST parser, then smoke-test verify-model.ps1 (exists / missing /
  MATCH / MISMATCH paths). Run with the same powershell that will run the
  scripts:  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\test-ps1-syntax.ps1
  Exit 0 = all passed.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $repo) { $repo = (Get-Location).Path }
Set-Location $repo

$pass = 0; $fail = 0
function Ok([string]$m) { $script:pass++; Write-Host "  PASS: $m" }
function Bad([string]$m) { $script:fail++; Write-Host "  FAIL: $m" }
function Check([string]$m, [bool]$c) { if ($c) { Ok $m } else { Bad $m } }

$files = @(
    "scripts/ple-ab.ps1",
    "scripts/collect-expert-trace.ps1",
    "scripts/verify-model.ps1",
    "scripts/tests/test-ple-ab.ps1",
    "scripts/tests/test-trace.ps1",
    "scripts/tests/test-ps1-syntax.ps1",
    "scripts/windows-release-build.ps1",
    "scripts/windows-rtx5070-validation.ps1"
)

Write-Host "== AST parse of changed PowerShell files =="
foreach ($f in $files) {
    $tokens = $null; $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repo $f), [ref]$tokens, [ref]$errors) | Out-Null
    if ($errors -and $errors.Count -gt 0) {
        Bad "$f parses ($($errors.Count) error(s))"
        foreach ($e in $errors | Select-Object -First 3) { Write-Host "       $($e.Extent.StartLineNumber): $($e.Message)" }
    } else {
        Ok "$f parses"
    }
}

Write-Host "== verify-model.ps1 functional smoke =="
$hostExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("verify-test-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    $good = Join-Path $tmp "pack.basalt"
    $content = [System.Text.Encoding]::UTF8.write
    [System.IO.File]::WriteAllBytes($good, [byte[]]((0..255) * 4))
    $sha = (Get-FileHash -LiteralPath $good -Algorithm SHA256).Hash.ToLowerInvariant()

    # present, no expectations -> exit 0, informational output, nothing claimed as PASS
    $out = & $hostExe -NoProfile -File (Join-Path $repo "scripts/verify-model.ps1") -Path $good 2>&1 | Out-String
    Check "no-expectation run exits 0" ($LASTEXITCODE -eq 0)
    Check "prints calculated sha256" ($out -match [regex]::Escape($sha))
    Check "states nothing was compared" ($out -match "NOT COMPARED")
    Check "does not claim MATCH without expectations" ($out -notmatch "VERIFY: MATCH")

    # expected size + sha -> MATCH, exit 0
    $out = & $hostExe -NoProfile -File (Join-Path $repo "scripts/verify-model.ps1") -Path $good -ExpectedSize 1024 -ExpectedSha $sha 2>&1 | Out-String
    Check "MATCH run exits 0" ($LASTEXITCODE -eq 0)
    Check "reports size MATCH" ($out -match "size check\s+: MATCH")
    Check "reports sha MATCH" ($out -match "sha check\s+: MATCH")

    # wrong expectations -> MISMATCH, exit 1
    $out = & $hostExe -NoProfile -File (Join-Path $repo "scripts/verify-model.ps1") -Path $good -ExpectedSize 999 -ExpectedSha ("0" * 64) 2>&1 | Out-String
    Check "MISMATCH run exits 1" ($LASTEXITCODE -eq 1)
    Check "reports size MISMATCH" ($out -match "size check\s+: MISMATCH")
    Check "reports sha MISMATCH" ($out -match "sha check\s+: MISMATCH")

    # missing file -> NOT FOUND, exit 1
    $out = & $hostExe -NoProfile -File (Join-Path $repo "scripts/verify-model.ps1") -Path (Join-Path $tmp "absent.basalt") 2>&1 | Out-String
    Check "missing file exits 1" ($LASTEXITCODE -eq 1)
    Check "reports NOT FOUND" ($out -match "NOT FOUND")

    # spaces in path survive
    $spaced = Join-Path $tmp "dir with spaces"
    New-Item -ItemType Directory -Path $spaced | Out-Null
    $f2 = Join-Path $spaced "pack file.basalt"
    [System.IO.File]::WriteAllBytes($f2, [byte[]](1..10))
    $out = & $hostExe -NoProfile -File (Join-Path $repo "scripts/verify-model.ps1") -Path $f2 -ExpectedSize 10 2>&1 | Out-String
    Check "spaces-in-path run exits 0 with MATCH" ($LASTEXITCODE -eq 0 -and $out -match "size check\s+: MATCH")
} finally {
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "test-ps1-syntax: $pass passed, $fail failed"
if ($fail -gt 0) { exit 1 }
exit 0
