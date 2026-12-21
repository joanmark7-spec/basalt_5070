# scripts\verify-model.ps1 - Stage 1: verify the Swift NVFP4 pack (run by the USER after download).
# Checks exact name, size and SHA-256 against the expected identification properties.
# Status before this script passes: USER VERIFICATION PENDING. No other script claims the file is verified.
param(
    [string]$Path = "models\Swift-Qwen4-35B-A3B-NVFP4.basalt"
)
$ExpectedSha = "e8b3afdd3494e4b6230fe15e627bda6fdac972787de7110701f55f3fce307052"
$ExpectedName = "Swift-Qwen4-35B-A3B-NVFP4.basalt"
# HF: 34.4 GB = 32.02 GiB. Exact byte count is recorded from the actual file and compared to 32.02 GiB +-0.1%.
$ExpectedGiB = 32.02

Write-Host "=== Swift NVFP4 model verification ==="
if (-not (Test-Path -LiteralPath $Path)) {
    Write-Host "STATUS: BLOCKED - file not found: $Path"
    exit 2
}
$f = Get-Item -LiteralPath $Path
Write-Host ("Filename : {0}" -f $f.Name)
Write-Host ("Size     : {0} bytes = {1:N3} GiB" -f $f.Length, ($f.Length / 1GB))
$nameOk = ($f.Name -eq $ExpectedName)
$giB = $f.Length / 1GB
$sizeOk = [math]::Abs($giB - $ExpectedGiB) -le ($ExpectedGiB * 0.001)
Write-Host ("Name check: {0} (expected {1})" -f $(if ($nameOk) {"PASS"} else {"FAIL"}), $ExpectedName)
Write-Host ("Size check: {0} (expected ~{1} GiB, +-0.1%)" -f $(if ($sizeOk) {"PASS"} else {"FAIL"}), $ExpectedGiB)

Write-Host "Computing SHA-256 (may take a few minutes on a 32 GiB file)..."
$sha = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower()
Write-Host ("SHA-256  : {0}" -f $sha)
$shaOk = ($sha -eq $ExpectedSha)
Write-Host ("Hash check: {0} (expected {1})" -f $(if ($shaOk) {"PASS"} else {"FAIL"}), $ExpectedSha)

if ($nameOk -and $sizeOk -and $shaOk) {
    Write-Host "STATUS: VERIFIED BY USER - file identity matches the expected Swift NVFP4 pack."
    exit 0
} else {
    Write-Host "STATUS: FAIL - mismatch with expected identification properties. DO NOT substitute another checkpoint."
    Write-Host "Investigate the discrepancy (download integrity, correct file) before any model-dependent measurement."
    exit 1
}
