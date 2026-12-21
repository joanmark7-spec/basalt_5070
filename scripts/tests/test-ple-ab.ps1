# scripts/tests/test-ple-ab.ps1 - deterministic tests for scripts/ple-ab.ps1 with a stub bench.
# Covers: setup guards, balanced pairing, identical args except --ple-io, unique run dirs,
# correct CSV columns, UNAVAILABLE (never 0) for missing counters, failure propagation,
# empty-output detection, paths with spaces. No GPU, no model.
$ErrorActionPreference = "Continue"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = Split-Path -Parent (Split-Path -Parent $here)
Set-Location $repo
$pass = 0; $fail = 0
function Ok([string]$m)  { $script:pass++; Write-Host "  PASS: $m" }
function Bad([string]$m) { $script:fail++; Write-Host "  FAIL: $m" }
function Check([string]$m, [bool]$c) { if ($c) { Ok $m } else { Bad $m } }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("ple-ab-test-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
$stub = Join-Path $repo "scripts/tests/stub-bench.sh"
& chmod +x $stub

# a model file with spaces and parentheses in its path
$modelDir = Join-Path $tmp "model dir (test)"
New-Item -ItemType Directory -Force -Path $modelDir | Out-Null
$model = Join-Path $modelDir "Swift dummy.basalt"
Set-Content -LiteralPath $model -Value "not a real model" -Encoding ascii

function Q([string]$s) { return "'" + ($s -replace "'", "''") + "'" }
# See test-trace.ps1 Build-Cmd: names unquoted, values quoted, [string[]] as one array literal.
function Build-Cmd([string]$scriptPath, [string[]]$argz) {
    $parts = @("&", (Q $scriptPath))
    $arrayParams = @("-ServeArgs", "-ExtraBenchArgs")
    $i = 0
    while ($i -lt $argz.Count) {
        $a = $argz[$i]
        if ($a -match '^-[A-Za-z][A-Za-z0-9]*$') {
            $vals = @(); $j = $i + 1
            while ($j -lt $argz.Count -and ($argz[$j] -notmatch '^-[A-Za-z][A-Za-z0-9]*$')) { $vals += $argz[$j]; $j++ }
            if ($arrayParams -contains $a) {
                $parts += ($a + " @(" + (($vals | ForEach-Object { Q $_ }) -join ",") + ")")
            } else {
                $parts += $a
                foreach ($v in $vals) { $parts += (Q $v) }
            }
            $i = $j
        } else {
            $parts += (Q $a); $i++
        }
    }
    return (($parts -join " ") + "; exit `$LASTEXITCODE")
}
function Invoke-PleAb([hashtable]$env2, [object[]]$argz) {
    $argz = @($argz | ForEach-Object { $_ })   # unroll nested arrays (comma lists do not)
    $saved = @{}
    foreach ($k in $env2.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, "$($env2[$k])") }
    try {
        $cmd = Build-Cmd (Join-Path $repo "scripts/ple-ab.ps1") $argz
        $out = & pwsh -NoProfile -Command $cmd 2>&1 | Out-String
        return @{ code = $LASTEXITCODE; out = $out }
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
}

Write-Host "== case 1: model missing -> exit 2, BLOCKED =="
$r = Invoke-PleAb @{} @("-Model", (Join-Path $tmp "no-such-model.basalt"), "-Bench", $stub, "-OutRoot", (Join-Path $tmp "o1"))
Check "exit code 2" ($r.code -eq 2)
Check "BLOCKED message names the path" ($r.out -match "BLOCKED" -and $r.out -match "no-such-model")

Write-Host "== case 2: bench missing -> exit 2 =="
$r = Invoke-PleAb @{} @("-Model", $model, "-Bench", (Join-Path $tmp "no-such-bench"), "-OutRoot", (Join-Path $tmp "o2"))
Check "exit code 2" ($r.code -eq 2)
Check "bench-not-found message" ($r.out -match "bench binary not found")

Write-Host "== case 3: happy path, Pairs=2 (4 runs), balanced order, UNAVAILABLE not 0 =="
$argsFile = Join-Path $tmp "args.txt"
$envOut = Join-Path $tmp "o3"
$r = Invoke-PleAb @{
    STUB_ARGS_FILE = $argsFile
    STUB_STDOUT    = "decode 12.5 tok/s prefill 1000 tok/s ttft 42.0 ms"
} @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut, "-Pairs", "2")
Check "exit code 0" ($r.code -eq 0)
$dirs = @(Get-ChildItem -LiteralPath $envOut -Directory -ErrorAction SilentlyContinue)
Check "exactly one experiment directory" ($dirs.Count -eq 1)
$runs = Join-Path $dirs[0].FullName "runs.csv"
Check "runs.csv exists" (Test-Path -LiteralPath $runs)
$rows = Import-Csv -LiteralPath $runs
Check "4 runs recorded" ($rows.Count -eq 4)
$seq = ($rows | ForEach-Object { $_.mode }) -join ","
Check "balanced order direct,ram,ram,direct (got $seq)" ($seq -eq "direct,ram,ram,direct")
Check "all statuses OK" (@($rows | Where-Object { $_.status -ne "OK" }).Count -eq 0)
Check "process_state is fresh-process for all" (@($rows | Where-Object { $_.process_state -ne "fresh-process" }).Count -eq 0)
Check "first run labeled first-run with UNKNOWN cache note" ($rows[0].cache_state -match "first-run" -and $rows[0].cache_state -match "UNKNOWN")
Check "later runs labeled repeat-run" ($rows[1].cache_state -match "repeat-run")
Check "missing counters are UNAVAILABLE, never 0" ($rows[0].process_working_set_bytes_peak -eq "UNAVAILABLE" -and $rows[0].gpu_util_percent_peak -eq "UNAVAILABLE")
Check "parsed ttft recorded from output" ($rows[0].ttft_ms -eq "42.0")
$dir1 = $dirs[0].FullName
foreach ($f in @("summary.md", "metric-probe.txt")) { Check "$f exists" (Test-Path -LiteralPath (Join-Path $dir1 $f)) }
Check "per-run stdout logs exist" (@(Get-ChildItem -LiteralPath $dir1 -Filter "*.stdout.log").Count -eq 4)
Check "per-run stderr logs exist" (@(Get-ChildItem -LiteralPath $dir1 -Filter "*.stderr.log").Count -eq 4)
Check "per-run command files exist" (@(Get-ChildItem -LiteralPath $dir1 -Filter "*.command.txt").Count -eq 4)
Check "per-run sample CSVs exist" (@(Get-ChildItem -LiteralPath $dir1 -Filter "*.samples.csv").Count -eq 4)
Check "model path with spaces recorded in summary" ((Get-Content -LiteralPath (Join-Path $dir1 "summary.md") -Raw) -match [regex]::Escape($model))

# argument checks against the stub recording
$invs = @(); $cur = $null
Get-Content -LiteralPath $argsFile | ForEach-Object {
    if ($_ -eq "INVOCATION") { if ($cur) { $invs += ,$cur }; $cur = @() } else { $cur += $_ }
}
if ($cur) { $invs += ,$cur }
Check "4 invocations" ($invs.Count -eq 4)
$modeOf = { param($inv) $i = [array]::IndexOf($inv, "--ple-io"); if ($i -ge 0) { $inv[$i + 1] } else { "" } }
$imodes = ($invs | ForEach-Object { & $modeOf $_ }) -join ","
Check "stub saw ple-io order direct,ram,ram,direct (got $imodes)" ($imodes -eq "direct,ram,ram,direct")
# identical argument vectors except the --ple-io value and --logs dir
$norm = { param($inv)
    $out = @(); $skip = $false
    for ($i = 0; $i -lt $inv.Count; $i++) {
        if ($skip) { $skip = $false; continue }
        if ($inv[$i] -eq "--ple-io") { $out += "<mode>"; $skip = $true; continue }
        if ($inv[$i] -eq "--logs")   { $out += "<logs>"; $skip = $true; continue }
        $out += $inv[$i]
    }
    ,($out -join "`n")
}
$n0 = & $norm $invs[0]; $n1 = & $norm $invs[1]; $n2 = & $norm $invs[2]; $n3 = & $norm $invs[3]
Check "pair 1 identical except mode/logs" ($n0 -eq $n1)
Check "pair 2 identical except mode/logs" ($n2 -eq $n3)
$mi = [array]::IndexOf($invs[0], "--model")
Check "model path with spaces is ONE token" ($mi -ge 0 -and $invs[0][$mi + 1] -eq $model)

Write-Host "== case 4: second experiment gets a fresh directory =="
$envOut4 = Join-Path $tmp "o4"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args4.txt"); STUB_STDOUT = "ok" } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut4, "-Pairs", "1")
Check "exit code 0" ($r.code -eq 0)
Check "one new directory" (@(Get-ChildItem -LiteralPath $envOut4 -Directory).Count -eq 1)

Write-Host "== case 5: nonzero child exit -> FAILED, script exit 1, no zero-faking =="
$envOut5 = Join-Path $tmp "o5"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args5.txt"); STUB_STDOUT = "some output"; STUB_EXIT = "5" } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut5, "-Pairs", "1")
Check "exit code 1" ($r.code -eq 1)
Check "STATUS FAILED printed" ($r.out -match "STATUS: FAILED")
$runs5 = Import-Csv -LiteralPath (Get-ChildItem -LiteralPath $envOut5 -Directory | Select-Object -First 1 | ForEach-Object { Join-Path $_.FullName "runs.csv" })
Check "status records FAILED_EXIT_5 (not 0, not OK)" (@($runs5 | Where-Object { $_.status -like "FAILED_EXIT_*" }).Count -eq 2)
Check "exit_code column keeps 5" ($runs5[0].exit_code -eq "5")

Write-Host "== case 6: empty stdout -> FAILED_EMPTY_OUTPUT =="
$envOut6 = Join-Path $tmp "o6"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args6.txt") } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut6, "-Pairs", "1")
Check "exit code 1" ($r.code -eq 1)
$runs6 = Import-Csv -LiteralPath (Get-ChildItem -LiteralPath $envOut6 -Directory | Select-Object -First 1 | ForEach-Object { Join-Path $_.FullName "runs.csv" })
Check "status FAILED_EMPTY_OUTPUT" (@($runs6 | Where-Object { $_.status -eq "FAILED_EMPTY_OUTPUT" }).Count -eq 2)

Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
Write-Host ""
Write-Host "test-ple-ab: $pass passed, $fail failed"
if ($fail -gt 0) { exit 1 } else { exit 0 }
