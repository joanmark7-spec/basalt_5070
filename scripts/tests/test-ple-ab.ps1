# scripts/tests/test-ple-ab.ps1 - deterministic tests for scripts/ple-ab.ps1 with a stub bench.
# Covers: setup guards, balanced pairing, identical args except --ple-io, unique run dirs,
# correct CSV columns, UNAVAILABLE (never 0) for missing counters, failure propagation,
# empty-output detection, paths with spaces, preset-driven kv/drafter/spec, default long
# contexts, sampler header/result checks (MEASUREMENT_INCOMPLETE), culture-invariant CSV.
# Metrics are parsed from REAL basalt-bench run-line shapes (src/program/bench_sessions.cpp
# :287/:315) using fixture files under scripts/tests/fixtures/ - never invented strings:
# correct decode, correct prefill (engine/wall separate), several benchmark runs, absent
# metrics (NOT_PARSED/UNAVAILABLE, never 0), changed output format and invalid values both
# -> PARSE_FAILED (never a successful measurement). The harness also passes the REAL
# prefill length (-p <ctx>, fixtures encode it as pp@CTX@), the preset gpu/vision/
# max-running (never implicit defaults) and the fixed decode set -t conv,struct,prose;
# decode_tps is the AGGREGATE total tokens / total time with per-fixture decode_*_tps
# columns. No GPU, no model.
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

function Test-InvPair($inv, $f, $v) { $i = [array]::IndexOf($inv, $f); return ($i -ge 0 -and ($i + 1) -lt $inv.Count -and $inv[$i + 1] -eq $v) }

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
$fixtureDefault = Get-Content -Raw -LiteralPath (Join-Path $here "fixtures/bench-stdout-default.txt")
$r = Invoke-PleAb @{
    STUB_ARGS_FILE = $argsFile
    STUB_STDOUT    = $fixtureDefault
} @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut, "-Pairs", "2", "-Contexts", "8192")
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
# blocking-defect fix: metrics come from the REAL bench run lines (bench_sessions.cpp:287/:315)
Check "decode_tps = AGGREGATE total tokens / total time (50.3, got $($rows[0].decode_tps))" ($rows[0].decode_tps -eq "50.3")
Check "decode_conv_tps = fixture's own tok/s (62.5, got $($rows[0].decode_conv_tps))" ($rows[0].decode_conv_tps -eq "62.5")
Check "decode_struct_tps (48.0, got $($rows[0].decode_struct_tps))" ($rows[0].decode_struct_tps -eq "48.0")
Check "decode_prose_tps (58.4, got $($rows[0].decode_prose_tps))" ($rows[0].decode_prose_tps -eq "58.4")
Check "prefill ENGINE tps parsed separately (4800.0, got $($rows[0].prefill_engine_tps))" ($rows[0].prefill_engine_tps -eq "4800.0")
Check "prefill WALL tps parsed separately (4610.0, got $($rows[0].prefill_wall_tps))" ($rows[0].prefill_wall_tps -eq "4610.0")
Check "ttft UNAVAILABLE - text output has no TTFT source (got $($rows[0].ttft_ms))" ($rows[0].ttft_ms -eq "UNAVAILABLE")
# review fix #2: ACTUAL generated tokens = sum of decode run lines (kDecode 1200+8192+1200)
Check "gen_tokens records actual generated tokens (10592, got $($rows[0].gen_tokens))" ($rows[0].gen_tokens -eq "10592")
Check "gen_tokens recorded for every run" (@($rows | Where-Object { $_.gen_tokens -ne "10592" }).Count -eq 0)
$dir1 = $dirs[0].FullName
foreach ($f in @("summary.md", "metric-probe.txt")) { Check "$f exists" (Test-Path -LiteralPath (Join-Path $dir1 $f)) }
Check "per-run stdout logs exist" (@(Get-ChildItem -LiteralPath $dir1 -Filter "*.stdout.log").Count -eq 4)
$pp8192Files = @(Get-ChildItem -LiteralPath $dir1 -Filter "*.stdout.log" |
    Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match "run 1 pp8192 8192 tokens" })
Check "stdout logs contain the REAL pp8192 prefill line ($($pp8192Files.Count) of 4)" ($pp8192Files.Count -eq 4)
Check "per-run stderr logs exist" (@(Get-ChildItem -LiteralPath $dir1 -Filter "*.stderr.log").Count -eq 4)
Check "per-run command files exist" (@(Get-ChildItem -LiteralPath $dir1 -Filter "*.command.txt").Count -eq 4)
Check "per-run sample CSVs exist" (@(Get-ChildItem -LiteralPath $dir1 -Filter "*.samples.csv").Count -eq 4)
Check "model path with spaces recorded in summary" ((Get-Content -LiteralPath (Join-Path $dir1 "summary.md") -Raw) -match [regex]::Escape($model))
$sumRaw = Get-Content -LiteralPath (Join-Path $dir1 "summary.md") -Raw
Check "summary lists preset --gpu 0 / --vision off / --max-running 1" ($sumRaw -match "--gpu 0" -and $sumRaw -match "--vision off" -and $sumRaw -match "--max-running 1")
Check "summary has no Hashtable interpolation artifact" ($sumRaw -notmatch "Hashtable")
Check "summary has no empty ( arm of this pair) clause" ($sumRaw -notmatch "arm of this pair")
# review fix #1: the CSV header must reach the sampler JOB (jobs see no caller variables)
$expectedHdr = "timestamp,run_tag,mode,process_count,process_working_set_bytes,process_private_bytes,process_page_faults_total,system_commit_used_bytes,system_available_ram_bytes,system_page_reads_per_sec,disk_read_bytes_per_sec_system,gpu_mem_used_mib,gpu_util_percent"
$hdr1 = Get-Content -LiteralPath (@(Get-ChildItem -LiteralPath $dir1 -Filter "*.samples.csv")[0].FullName) -TotalCount 1
Check "samples CSV header passed into the job (got: $hdr1)" ($hdr1 -eq $expectedHdr)
# review fix #6: Swift preset parameters passed explicitly, no implicit engine defaults
$cmd0 = Get-Content -LiteralPath (Join-Path $dir1 "c8192-p1-direct.command.txt") -Raw
Check "command carries preset --kv int8" ($cmd0 -match "--kv\s+int8")
Check "command carries preset --drafter dflash2" ($cmd0 -match "--drafter\s+dflash2")
Check "command carries preset --spec 8" ($cmd0 -match "--spec\s+8")
Check "command carries -p 8192 (the REAL prefill length of this point)" ($cmd0 -match "\s-p\s+8192")
Check "command carries -t conv,struct,prose (fixed decode set)" ($cmd0 -match "\s-t\s+conv,struct,prose")
Check "command carries preset --gpu 0" ($cmd0 -match "--gpu\s+0")
Check "command carries preset --vision off" ($cmd0 -match "--vision\s+off")
Check "command carries preset --max-running 1" ($cmd0 -match "--max-running\s+1")
Check "max_context column present and 8192" (@($rows | Where-Object { $_.max_context -ne "8192" }).Count -eq 0)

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
# argv pairs from the ACTUAL exec - not only the recorded command text
Check "-p 8192 present in argv" (Test-InvPair $invs[0] "-p" "8192")
Check "-t conv,struct,prose present in argv" (Test-InvPair $invs[0] "-t" "conv,struct,prose")
Check "--gpu 0 present in argv" (Test-InvPair $invs[0] "--gpu" "0")
Check "--vision off present in argv" (Test-InvPair $invs[0] "--vision" "off")
Check "--max-running 1 present in argv" (Test-InvPair $invs[0] "--max-running" "1")
Check "--max-context 8192 still present in argv" (Test-InvPair $invs[0] "--max-context" "8192")

Write-Host "== case 4: second experiment gets a fresh directory =="
$envOut4 = Join-Path $tmp "o4"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args4.txt"); STUB_STDOUT = $fixtureDefault } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut4, "-Pairs", "1", "-Contexts", "8192")
Check "exit code 0" ($r.code -eq 0)
Check "one new directory" (@(Get-ChildItem -LiteralPath $envOut4 -Directory).Count -eq 1)

Write-Host "== case 5: nonzero child exit -> FAILED, script exit 1, no zero-faking =="
$envOut5 = Join-Path $tmp "o5"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args5.txt"); STUB_STDOUT = "some output"; STUB_EXIT = "5" } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut5, "-Pairs", "1", "-Contexts", "8192")
Check "exit code 1" ($r.code -eq 1)
Check "STATUS FAILED printed" ($r.out -match "STATUS: FAILED")
$runs5 = Import-Csv -LiteralPath (Get-ChildItem -LiteralPath $envOut5 -Directory | Select-Object -First 1 | ForEach-Object { Join-Path $_.FullName "runs.csv" })
Check "status records FAILED_EXIT_5 (not 0, not OK)" (@($runs5 | Where-Object { $_.status -like "FAILED_EXIT_*" }).Count -eq 2)
Check "exit_code column keeps 5" ($runs5[0].exit_code -eq "5")

Write-Host "== case 6: empty stdout -> FAILED_EMPTY_OUTPUT =="
$envOut6 = Join-Path $tmp "o6"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args6.txt") } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut6, "-Pairs", "1", "-Contexts", "8192")
Check "exit code 1" ($r.code -eq 1)
$runs6 = Import-Csv -LiteralPath (Get-ChildItem -LiteralPath $envOut6 -Directory | Select-Object -First 1 | ForEach-Object { Join-Path $_.FullName "runs.csv" })
Check "status FAILED_EMPTY_OUTPUT" (@($runs6 | Where-Object { $_.status -eq "FAILED_EMPTY_OUTPUT" }).Count -eq 2)

Write-Host "== case 7: default contexts are short + LONG, preset params in every run =="
$envOut7 = Join-Path $tmp "o7"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args7.txt"); STUB_STDOUT = $fixtureDefault } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut7, "-Pairs", "1")
Check "exit code 0" ($r.code -eq 0)
$runs7 = Import-Csv -LiteralPath (Get-ChildItem -LiteralPath $envOut7 -Directory | Select-Object -First 1 | ForEach-Object { Join-Path $_.FullName "runs.csv" })
Check "6 runs (3 contexts x 2 modes)" ($runs7.Count -eq 6)
# blocking-defect fix: real run lines present -> every row carries the parsed sum (never 0)
Check "gen_tokens parsed in every row (10592, got $($runs7[0].gen_tokens))" (@($runs7 | Where-Object { $_.gen_tokens -ne "10592" }).Count -eq 0)
Check "decode_tps aggregate in every row (50.3, bad $((@($runs7 | Where-Object { $_.decode_tps -ne "50.3" })).Count))" (@($runs7 | Where-Object { $_.decode_tps -ne "50.3" }).Count -eq 0)
$ctxSeq = ($runs7 | ForEach-Object { $_.max_context }) -join ","
Check "contexts 8192,8192,32768,32768,65536,65536 (got $ctxSeq)" ($ctxSeq -eq "8192,8192,32768,32768,65536,65536")
$seq7 = ($runs7 | ForEach-Object { $_.mode }) -join ","
Check "balanced direct,ram per context (got $seq7)" ($seq7 -eq "direct,ram,direct,ram,direct,ram")
$invs7 = @(); $cur7 = $null
Get-Content -LiteralPath (Join-Path $tmp "args7.txt") | ForEach-Object {
    if ($_ -eq "INVOCATION") { if ($cur7) { $invs7 += ,$cur7 }; $cur7 = @() } else { $cur7 += $_ }
}
if ($cur7) { $invs7 += ,$cur7 }
Check "6 invocations recorded" ($invs7.Count -eq 6)
$allPreset = $true
foreach ($inv in $invs7) {
    $iKv = [array]::IndexOf($inv, "--kv"); $iDr = [array]::IndexOf($inv, "--drafter"); $iSp = [array]::IndexOf($inv, "--spec")
    if ($iKv -lt 0 -or $inv[$iKv + 1] -ne "int8") { $allPreset = $false }
    if ($iDr -lt 0 -or $inv[$iDr + 1] -ne "dflash2") { $allPreset = $false }
    if ($iSp -lt 0 -or $inv[$iSp + 1] -ne "8") { $allPreset = $false }
}
Check "every invocation carries preset kv/drafter/spec (int8/dflash2/8)" ($allPreset)
$allPreset2 = $true
foreach ($inv in $invs7) {
    $iG = [array]::IndexOf($inv, "--gpu"); $iV = [array]::IndexOf($inv, "--vision"); $iR = [array]::IndexOf($inv, "--max-running")
    if ($iG -lt 0 -or $inv[$iG + 1] -ne "0") { $allPreset2 = $false }
    if ($iV -lt 0 -or $inv[$iV + 1] -ne "off") { $allPreset2 = $false }
    if ($iR -lt 0 -or $inv[$iR + 1] -ne "1") { $allPreset2 = $false }
}
Check "every invocation carries preset gpu/vision/max-running (0/off/1)" ($allPreset2)
$cmds7 = @(Get-ChildItem -LiteralPath (Get-ChildItem -LiteralPath $envOut7 -Directory | Select-Object -First 1 | ForEach-Object { $_.FullName }) -Filter "*.command.txt")
$has32 = @($cmds7 | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match "--max-context\s+32768" }).Count -gt 0
$has65 = @($cmds7 | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match "--max-context\s+65536" }).Count -gt 0
Check "long context 32768 present in commands" ($has32)
Check "long context 65536 present in commands" ($has65)
$hasP8 = @($cmds7 | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match "\s-p\s+8192" }).Count -eq 2
Check "commands for 8192 carry -p 8192 ($hasP8)" $hasP8
$hasP32 = @($cmds7 | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match "\s-p\s+32768" }).Count -eq 2
Check "commands for 32768 carry -p 32768 ($hasP32)" $hasP32
$hasP65 = @($cmds7 | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match "\s-p\s+65536" }).Count -eq 2
Check "commands for 65536 carry -p 65536 ($hasP65)" $hasP65
Check "all 6 commands carry -t conv,struct,prose" (@($cmds7 | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match "\s-t\s+conv,struct,prose" }).Count -eq 6)
# the ACTUAL stdout lines - not only the passed arguments
$dir7 = Get-ChildItem -LiteralPath $envOut7 -Directory | Select-Object -First 1
function Test-PpLine([string]$d, [string]$filter, [string]$pat, [int]$want) {
    $n = @(Get-ChildItem -LiteralPath $d -Filter $filter | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match $pat }).Count
    return ($n -eq $want)
}
Check "stdout logs contain the REAL pp8192 line (2 of 2)" (Test-PpLine $dir7.FullName "c8192-*.stdout.log" "run 1 pp8192 8192 tokens" 2)
Check "stdout logs contain the REAL pp32768 line (2 of 2)" (Test-PpLine $dir7.FullName "c32768-*.stdout.log" "run 1 pp32768 32768 tokens" 2)
Check "stdout logs contain the REAL pp65536 line (2 of 2)" (Test-PpLine $dir7.FullName "c65536-*.stdout.log" "run 1 pp65536 65536 tokens" 2)

Write-Host "== case 8: sampler failure -> MEASUREMENT_INCOMPLETE (never OK), exit 1 =="
$envOut8 = Join-Path $tmp "o8"
$r = Invoke-PleAb @{ PLE_TEST_SAMPLER_FAIL = "1"; STUB_ARGS_FILE = (Join-Path $tmp "args8.txt"); STUB_STDOUT = $fixtureDefault } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut8, "-Pairs", "1", "-Contexts", "8192")
Check "exit code 1" ($r.code -eq 1)
Check "STATUS FAILED printed" ($r.out -match "STATUS: FAILED")
Check "no STATUS OK anywhere" ($r.out -notmatch "STATUS: OK")
$dir8 = Get-ChildItem -LiteralPath $envOut8 -Directory | Select-Object -First 1
$runs8 = Import-Csv -LiteralPath (Join-Path $dir8.FullName "runs.csv")
Check "both rows MEASUREMENT_INCOMPLETE" (@($runs8 | Where-Object { $_.status -eq "MEASUREMENT_INCOMPLETE" }).Count -eq 2)
Check "no row claims OK" (@($runs8 | Where-Object { $_.status -eq "OK" }).Count -eq 0)
Check "sampler column records SAMPLER_FAILED" (@($runs8 | Where-Object { $_.sampler -eq "SAMPLER_FAILED" }).Count -eq 2)
Check "sampler errors logged" (Test-Path -LiteralPath (Join-Path $dir8.FullName "sampler-errors.log"))
Check "summary defines MEASUREMENT_INCOMPLETE" ((Get-Content -LiteralPath (Join-Path $dir8.FullName "summary.md") -Raw) -match "MEASUREMENT_INCOMPLETE")

Write-Host "== case 9: ru-RU (comma decimal) locale -> culture-invariant CSV =="
$envOut9 = Join-Path $tmp "o9"
$pwshExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$pleAbAbs = Join-Path $repo "scripts/ple-ab.ps1"
function Q9([string]$x) { return "'" + ($x -replace "'", "''") + "'" }
$inner = "& " + (Q9 $pleAbAbs) + " -Model " + (Q9 $model) + " -Bench " + (Q9 $stub) +
         " -OutRoot " + (Q9 $envOut9) + " -Pairs 1 -Contexts 8192"
$pre = "[cultureinfo]::CurrentCulture=[cultureinfo]::GetCultureInfo('ru-RU'); [cultureinfo]::CurrentUICulture=[cultureinfo]::GetCultureInfo('ru-RU'); "
$savedRows = [Environment]::GetEnvironmentVariable("PLE_TEST_SAMPLE_ROWS")
$savedArgs9 = [Environment]::GetEnvironmentVariable("STUB_ARGS_FILE")
$savedOut9 = [Environment]::GetEnvironmentVariable("STUB_STDOUT")
[Environment]::SetEnvironmentVariable("PLE_TEST_SAMPLE_ROWS", "1")
[Environment]::SetEnvironmentVariable("STUB_ARGS_FILE", (Join-Path $tmp "args9.txt"))
$fixture9 = Get-Content -Raw -LiteralPath (Join-Path $here "fixtures/bench-stdout-default.txt")
[Environment]::SetEnvironmentVariable("STUB_STDOUT", $fixture9)
try {
    $out9 = & $pwshExe -NoProfile -Command ($pre + $inner + "; exit `$LASTEXITCODE") 2>&1 | Out-String
    $rc9 = $LASTEXITCODE
} finally {
    [Environment]::SetEnvironmentVariable("PLE_TEST_SAMPLE_ROWS", $savedRows)
    [Environment]::SetEnvironmentVariable("STUB_ARGS_FILE", $savedArgs9)
    [Environment]::SetEnvironmentVariable("STUB_STDOUT", $savedOut9)
}
Check "exit code 0 under ru-RU" ($rc9 -eq 0)
$dir9 = Get-ChildItem -LiteralPath $envOut9 -Directory | Select-Object -First 1
$runs9raw = Get-Content -LiteralPath (Join-Path $dir9.FullName "runs.csv") -Raw
$runs9 = Import-Csv -LiteralPath (Join-Path $dir9.FullName "runs.csv")
Check "runs.csv parses with full column count" ($runs9.Count -eq 2 -and $runs9[0].mode -eq "direct")
Check "ttft-style numeric field uses a DOT (0.1, got '$($runs9[0].system_page_reads_per_sec_peak)')" ($runs9[0].system_page_reads_per_sec_peak -eq "0.1")
Check "disk peak uses a DOT (1234.5, got '$($runs9[0].disk_read_bytes_per_sec_system_peak)')" ($runs9[0].disk_read_bytes_per_sec_system_peak -eq "1234.5")
Check "ws peak formatted invariant (1234567.0)" ($runs9[0].process_working_set_bytes_peak -eq "1234567.0")
# parsed bench metrics must keep the DOT under ru-RU too (comma would corrupt the CSV)
Check "decode_tps aggregate invariant under ru-RU (50.3, got '$($runs9[0].decode_tps)')" ($runs9[0].decode_tps -eq "50.3")
Check "decode_conv_tps invariant under ru-RU (62.5, got '$($runs9[0].decode_conv_tps)')" ($runs9[0].decode_conv_tps -eq "62.5")
Check "prefill engine invariant under ru-RU (4800.0, got '$($runs9[0].prefill_engine_tps)')" ($runs9[0].prefill_engine_tps -eq "4800.0")
# a comma-decimal would add an extra column: every data line must have exactly 28 fields
$badLines9 = @($runs9raw -split "`r?`n" | Where-Object { $_ -match "\S" -and (($_ -split ",").Count -ne 28) })
Check "every runs.csv line has exactly 28 fields (got $($badLines9.Count) bad)" ($badLines9.Count -eq 0)
$samples9 = Get-Content -LiteralPath (Join-Path $dir9.FullName "c8192-p1-direct.samples.csv") -Raw
Check "samples CSV keeps dot decimals (0.123, 1234.5)" ($samples9 -match "0\.123" -and $samples9 -match "1234\.5")
# 13 fields per sample line; a comma-decimal would make 14
$badS9 = @((Get-Content -LiteralPath (Join-Path $dir9.FullName "c8192-p1-direct.samples.csv")) | Where-Object { $_ -match "\S" -and (($_ -split ",").Count -ne 13) })
Check "every sample line has exactly 13 fields (got $($badS9.Count) bad)" ($badS9.Count -eq 0)


function Get-Rows([string]$outRoot) {
    $d = Get-ChildItem -LiteralPath $outRoot -Directory | Select-Object -First 1
    return @(Import-Csv -LiteralPath (Join-Path $d.FullName "runs.csv"))
}
function Fx([string]$name) { return Get-Content -Raw -LiteralPath (Join-Path $here "fixtures/$name") }

Write-Host "== case 10: correct decode from real run lines; absent prefill metrics -> NOT_PARSED =="
$envOut10 = Join-Path $tmp "o10"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args10.txt"); STUB_STDOUT = (Fx "bench-stdout-decode-only.txt") } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut10, "-Pairs", "1", "-Contexts", "8192")
Check "exit code 0" ($r.code -eq 0)
$runs10 = Get-Rows $envOut10
Check "all rows OK" (@($runs10 | Where-Object { $_.status -ne "OK" }).Count -eq 0)
Check "decode_tps aggregate (50.3, got $($runs10[0].decode_tps))" ($runs10[0].decode_tps -eq "50.3")
Check "decode_conv_tps fixture value (62.5, got $($runs10[0].decode_conv_tps))" ($runs10[0].decode_conv_tps -eq "62.5")
Check "decode_struct_tps fixture value (48.0, got $($runs10[0].decode_struct_tps))" ($runs10[0].decode_struct_tps -eq "48.0")
Check "decode_prose_tps fixture value (58.4, got $($runs10[0].decode_prose_tps))" ($runs10[0].decode_prose_tps -eq "58.4")
Check "gen_tokens sum of decode tokens (10592, got $($runs10[0].gen_tokens))" ($runs10[0].gen_tokens -eq "10592")
Check "prefill engine NOT_PARSED, never 0 (got $($runs10[0].prefill_engine_tps))" ($runs10[0].prefill_engine_tps -eq "NOT_PARSED")
Check "prefill wall NOT_PARSED, never 0 (got $($runs10[0].prefill_wall_tps))" ($runs10[0].prefill_wall_tps -eq "NOT_PARSED")
Check "ttft UNAVAILABLE (no source, got $($runs10[0].ttft_ms))" ($runs10[0].ttft_ms -eq "UNAVAILABLE")

Write-Host "== case 11: correct prefill, engine and wall SEPARATE; absent decode metrics -> NOT_PARSED =="
$envOut11 = Join-Path $tmp "o11"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args11.txt"); STUB_STDOUT = (Fx "bench-stdout-prefill-only.txt") } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut11, "-Pairs", "1", "-Contexts", "8192")
Check "exit code 0" ($r.code -eq 0)
$runs11 = Get-Rows $envOut11
Check "all rows OK" (@($runs11 | Where-Object { $_.status -ne "OK" }).Count -eq 0)
Check "prefill engine tps (4800.0, got $($runs11[0].prefill_engine_tps))" ($runs11[0].prefill_engine_tps -eq "4800.0")
Check "prefill wall tps separate value (4610.0, got $($runs11[0].prefill_wall_tps))" ($runs11[0].prefill_wall_tps -eq "4610.0")
Check "decode_tps NOT_PARSED, never 0 (got $($runs11[0].decode_tps))" ($runs11[0].decode_tps -eq "NOT_PARSED")
Check "decode_conv_tps NOT_PARSED when fixture absent (got $($runs11[0].decode_conv_tps))" ($runs11[0].decode_conv_tps -eq "NOT_PARSED")
Check "decode_struct_tps NOT_PARSED (got $($runs11[0].decode_struct_tps))" ($runs11[0].decode_struct_tps -eq "NOT_PARSED")
Check "decode_prose_tps NOT_PARSED (got $($runs11[0].decode_prose_tps))" ($runs11[0].decode_prose_tps -eq "NOT_PARSED")
Check "gen_tokens NOT_PARSED, never 0 (got $($runs11[0].gen_tokens))" ($runs11[0].gen_tokens -eq "NOT_PARSED")

Write-Host "== case 12: several benchmark runs (reps=2) aggregated correctly =="
$envOut12 = Join-Path $tmp "o12"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args12.txt"); STUB_STDOUT = (Fx "bench-stdout-reps2.txt") } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut12, "-Pairs", "1", "-Contexts", "8192")
Check "exit code 0" ($r.code -eq 0)
$runs12 = Get-Rows $envOut12
Check "all rows OK" (@($runs12 | Where-Object { $_.status -ne "OK" }).Count -eq 0)
Check "decode_tps AGGREGATE over 6 run lines (50.0, got $($runs12[0].decode_tps))" ($runs12[0].decode_tps -eq "50.0")
Check "decode_conv_tps = mean of 2 conv runs (61.2, got $($runs12[0].decode_conv_tps))" ($runs12[0].decode_conv_tps -eq "61.2")
Check "decode_struct_tps = mean of 2 struct runs (47.8, got $($runs12[0].decode_struct_tps))" ($runs12[0].decode_struct_tps -eq "47.8")
Check "decode_prose_tps = mean of 2 prose runs (57.7, got $($runs12[0].decode_prose_tps))" ($runs12[0].decode_prose_tps -eq "57.7")
Check "gen_tokens sum over 6 run lines (21184, got $($runs12[0].gen_tokens))" ($runs12[0].gen_tokens -eq "21184")
Check "prefill engine mean over 2 runs (4775.0, got $($runs12[0].prefill_engine_tps))" ($runs12[0].prefill_engine_tps -eq "4775.0")
Check "prefill wall mean over 2 runs (4595.0, got $($runs12[0].prefill_wall_tps))" ($runs12[0].prefill_wall_tps -eq "4595.0")

Write-Host "== case 13: absent TTFT source -> UNAVAILABLE; embedded 'ttft N ms' junk never invents it =="
$envOut13 = Join-Path $tmp "o13"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args13.txt"); STUB_STDOUT = (Fx "bench-stdout-ttft-junk.txt") } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut13, "-Pairs", "1", "-Contexts", "8192")
Check "exit code 0" ($r.code -eq 0)
$runs13 = Get-Rows $envOut13
Check "all rows OK (run lines are valid)" (@($runs13 | Where-Object { $_.status -ne "OK" }).Count -eq 0)
Check "ttft stays UNAVAILABLE although stdout says 'ttft 42.0 ms' (got $($runs13[0].ttft_ms))" ($runs13[0].ttft_ms -eq "UNAVAILABLE")
Check "other metrics still parsed (aggregate 50.3)" ($runs13[0].decode_tps -eq "50.3")

Write-Host "== case 14: changed output format -> PARSE_FAILED, never a successful measurement =="
$envOut14 = Join-Path $tmp "o14"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args14.txt"); STUB_STDOUT = (Fx "bench-stdout-changed-format.txt") } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut14, "-Pairs", "1", "-Contexts", "8192")
Check "exit code 1 (PARSE_FAILED fails the experiment)" ($r.code -eq 1)
Check "STATUS FAILED printed" ($r.out -match "STATUS: FAILED")
Check "no STATUS OK anywhere" ($r.out -notmatch "STATUS: OK")
$runs14 = Get-Rows $envOut14
Check "every row PARSE_FAILED" (@($runs14 | Where-Object { $_.status -ne "PARSE_FAILED" }).Count -eq 0)
Check "metrics marked PARSE_FAILED, never numbers (decode got $($runs14[0].decode_tps))" ($runs14[0].decode_tps -eq "PARSE_FAILED" -and $runs14[0].prefill_engine_tps -eq "PARSE_FAILED" -and $runs14[0].gen_tokens -eq "PARSE_FAILED" -and $runs14[0].decode_conv_tps -eq "PARSE_FAILED" -and $runs14[0].decode_prose_tps -eq "PARSE_FAILED")
Check "ttft still UNAVAILABLE (no source)" ($runs14[0].ttft_ms -eq "UNAVAILABLE")

Write-Host "== case 15: invalid values (negative / non-numeric) -> PARSE_FAILED =="
$envOut15 = Join-Path $tmp "o15"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args15.txt"); STUB_STDOUT = (Fx "bench-stdout-invalid-values.txt") } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut15, "-Pairs", "1", "-Contexts", "8192")
Check "exit code 1 (invalid values fail the experiment)" ($r.code -eq 1)
Check "no STATUS OK anywhere" ($r.out -notmatch "STATUS: OK")
$runs15 = Get-Rows $envOut15
Check "every row PARSE_FAILED" (@($runs15 | Where-Object { $_.status -ne "PARSE_FAILED" }).Count -eq 0)
Check "no metric becomes a number or 0 (decode got $($runs15[0].decode_tps))" ($runs15[0].decode_tps -eq "PARSE_FAILED" -and $runs15[0].gen_tokens -eq "PARSE_FAILED" -and $runs15[0].decode_conv_tps -eq "PARSE_FAILED" -and $runs15[0].decode_struct_tps -eq "PARSE_FAILED")

Write-Host "== case 16: decode line with tok/s = 0 -> PARSE_FAILED (no NaN/inf aggregate) =="
$envOut16 = Join-Path $tmp "o16"
$r = Invoke-PleAb @{ STUB_ARGS_FILE = (Join-Path $tmp "args16.txt"); STUB_STDOUT = (Fx "bench-stdout-zero-tps.txt") } `
     @("-Model", $model, "-Bench", $stub, "-OutRoot", $envOut16, "-Pairs", "1", "-Contexts", "8192")
Check "exit 1 (zero tok/s is an invalid value)" ($r.code -eq 1)
Check "no STATUS OK anywhere" ($r.out -notmatch "STATUS: OK")
$runs16 = Get-Rows $envOut16
Check "every row PARSE_FAILED" (@($runs16 | Where-Object { $_.status -ne "PARSE_FAILED" }).Count -eq 0)
Check "decode_tps PARSE_FAILED, never NaN/0 (got $($runs16[0].decode_tps))" ($runs16[0].decode_tps -eq "PARSE_FAILED")
Check "per-fixture columns PARSE_FAILED too (got $($runs16[0].decode_struct_tps))" ($runs16[0].decode_struct_tps -eq "PARSE_FAILED")

Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
Write-Host ""
Write-Host "test-ple-ab: $pass passed, $fail failed"
if ($fail -gt 0) { exit 1 } else { exit 0 }
