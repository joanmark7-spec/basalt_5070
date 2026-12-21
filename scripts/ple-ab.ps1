# scripts/ple-ab.ps1 - Stage 2: PLE IQ4_NL Direct vs RAM A/B harness (review fixes 2026-12-21).
#
# Design rules (docs/fork-5070/GPU_BENCHMARKS.md is the protocol):
#   * Balanced PAIRED ordering PER CONTEXT: pair1 direct->ram, pair2 ram->direct, ...
#     so Windows file-cache warming cannot systematically favour the second mode.
#   * Every run is a FRESH bench process. Labels say "first-run"/"repeat-run"; this script NEVER
#     claims a cold OS file cache (that state is not established here) and never clears caches.
#   * Parameters come from the Swift preset (single source): model identity, --gpu, --kv,
#     --drafter (Swift: dflash2), --spec, --vision, --max-running, max-context; nothing falls
#     back to an implicit engine default. The ONLY preset field not passed as-is is --ple-io:
#     it is the A/B variable itself (both arms, direct and ram, are passed explicitly).
#     Contexts default to short + long points (8192, 32768, 65536), each capped by the
#     preset's max-context; every point runs the REAL prefill length via -p $ctx together
#     with --max-context $ctx and the fixed decode set -t conv,struct,prose.
#   * Unique experiment directory: raw stdout, raw stderr, exact command, per-run engine logs
#     (--logs), sample CSVs, runs.csv, summary.md. Nothing is overwritten.
#   * Metrics: UNAVAILABLE (no real source for this metric, e.g. ttft_ms) and NOT_PARSED (the
#     metric's line is absent from output) and PARSE_FAILED (stdout format not recognized - never
#     a successful measurement) and 0 (real zero) are four distinct values. Failed runs never
#     become zeros. Nonzero exit if any required run fails.
#   * Sampler contract: the CSV header is passed INTO the job (jobs see no caller variables), the
#     job's errors and the CSV's header/data rows are verified, and any sampler problem makes the
#     run MEASUREMENT_INCOMPLETE - never OK - and fails the experiment (exit 1).
#   * CSV serialization is culture-invariant: every number is formatted with InvariantCulture and
#     every field is RFC4180-escaped, so a non-English Windows locale cannot corrupt columns.
#   * Test hook: PLE_TEST_SAMPLER_FAIL=1 makes the sampler job throw right after the header
#     (regression tests for MEASUREMENT_INCOMPLETE; never set it for real measurements).
#
# Metric dictionary (source / unit / scope / interval / limits):
#   process_working_set_bytes     Win32_Process.WorkingSetSize summed over the bench process tree
#                                / bytes / this experiment's processes / 1 s / CIM class (locale-free);
#                                bench spawns the engine as a child, the tree is followed by ParentProcessId
#   process_private_bytes         Win32_Process.PrivatePageCount (same tree) / bytes / 1 s / commit, not RAM
#   process_page_faults_total     Win32_PerfRawData_PerfProc_Process.PageFaults (cumulative; delta reported)
#                                / faults / this experiment's processes / 1 s / includes SOFT faults -
#                                NOT the hard-fault metric; UNAVAILABLE if the perf class is missing
#   system_commit_used_bytes      Win32_OperatingSystem (TotalVirtual - FreeVirtual) * 1024 / bytes /
#                                SYSTEM-WIDE / 1 s / locale-free CIM
#   system_available_ram_bytes    Win32_OperatingSystem.FreePhysicalMemory * 1024 / bytes / SYSTEM-WIDE / 1 s
#   system_page_reads_per_sec     Get-Counter '\Memory\Page Reads/sec' (fallback '\Memory\Pages Input/sec')
#                                / events per second / SYSTEM-WIDE / 1 s / hard-fault SERVICING DISK proxy;
#                                English counter names may be missing on localized Windows -> UNAVAILABLE;
#                                NOT process page faults and NOT disk throughput
#   disk_read_bytes_per_sec_system Get-Counter '\PhysicalDisk(_Total)\Bytes Read/sec' (fallback '*')
#                                / bytes per second / SYSTEM-WIDE (NOT basalt-specific) / 1 s /
#                                rate counter, cooked value; localized names -> UNAVAILABLE
#   gpu_mem_used_mib, gpu_util_percent  nvidia-smi query / MiB, percent / GPU 0 / 1 s / needs nvidia-smi
#   ttft_ms                     parsed ONLY from a strict "ttft N ms" line on bench stdout /
#                                ms / per run / UNAVAILABLE otherwise - the text output has NO
#                                TTFT line (first_token_s exists only in -o json), so a number
#                                near the letters "ttft" in other text is never taken (never invented)
#   prefill_engine_tps,
#   prefill_wall_tps            means over the prefill run lines, engine and wall KEPT SEPARATE
#                                ("run N ppD D tokens, E t/s engine, W t/s wall",
#                                bench_sessions.cpp:315) / tok/s / per run /
#                                NOT_PARSED when the line is absent; PARSE_FAILED on bad format
#   decode_tps                  AGGREGATE decode throughput = total generated tokens divided
#                                by total decode time over ALL decode run lines (each line
#                                contributes tokens/tok_s seconds; bench_sessions.cpp:287) /
#                                tok/s / per run / NOT_PARSED when the line is absent;
#                                PARSE_FAILED on bad format. NOT a mean of fixture speeds -
#                                the per-fixture numbers live in their own columns
#   decode_conv_tps,
#   decode_struct_tps,
#   decode_prose_tps            each fixture's own tok/s, mean over that fixture's run lines
#                                (the same per-test mean the bench report table shows) / tok/s /
#                                per run / NOT_PARSED when the fixture did not run;
#                                PARSE_FAILED on bad format. A decode line with tok/s <= 0 is
#                                an invalid value -> PARSE_FAILED (it would poison the
#                                aggregate division with NaN/infinity)
#   gen_tokens                   ACTUAL generated tokens: sum over the bench decode run lines
#                                ("run N <test> X tok/s, Y tokens", bench_sessions.cpp:287);
#                                per run / NOT_PARSED when the output lacks them. Generation
#                                length itself is the bench's per-fixture kDecode table
#                                (bench_common.hpp:114: conv 1200, struct 8192, prose 1200) -
#                                there is no CLI length flag for the bench, so none is passed.
param(
    [string]$Model = "",            # empty = take presets/qwen4-5070.json models[0].model (single source)
    [string]$Bench = "bin\basalt-bench.exe",
    [string]$Preset = "presets\qwen4-5070.json",
    [string]$OutRoot = "bench-results\ple-ab",
    [int[]]$Contexts = @(8192, 32768, 65536),  # short + LONG contexts; each capped by preset max-context
    [int]$Pairs = 4,                # each pair runs both modes once -> 2*Pairs runs PER CONTEXT
    [string]$Kv = "",               # empty = preset models[0].kv      (Swift preset: int8)
    [string]$Drafter = "",          # empty = preset models[0].drafter (Swift preset: dflash2)
    [int]$Spec = -1,                # -1 = preset models[0].spec       (Swift preset: 8)
    [int]$Seed = 1,                 # fixed seed: identical sampled fixtures in both branches (0 = omit)
    [string[]]$ExtraBenchArgs = @()
)
$ErrorActionPreference = "Continue"
# Relative paths (preset, model, bench, OutRoot) resolve against the repo root regardless of CWD.
if ($PSScriptRoot) { Set-Location (Split-Path -Parent $PSScriptRoot) }
$script:MetricProbe = @{}

function Read-SwiftPreset([string]$presetPath) {
    # The preset is the single source of the A/B parameters. Every required field must be
    # present: a missing key is a setup failure, never a silent engine default.
    if (-not (Test-Path -LiteralPath $presetPath)) { throw "preset not found: $presetPath" }
    $text = Get-Content -LiteralPath $presetPath -Raw -Encoding UTF8
    $text = ($text -split "`n" | ForEach-Object { if ($_ -match '^\s*//') { '' } else { $_ } }) -join "`n"
    $j = $text | ConvertFrom-Json
    $m0 = $j.models[0]
    if (-not $m0) { throw "preset $presetPath has models[0]" }
    foreach ($f in @("model", "kv", "drafter", "spec", "max-context", "gpu", "vision", "max-running", "ple-io")) {
        $v = $m0.$f
        if (-not $v -and $v -ne 0) { throw "preset $presetPath has models[0].$f" }
    }
    $base = Split-Path -Parent (Resolve-Path -LiteralPath $presetPath)
    return @{
        model      = [IO.Path]::GetFullPath((Join-Path $base $m0.model))
        kv         = "$($m0.kv)"
        drafter    = "$($m0.drafter)"
        spec       = [int]$m0.spec
        maxContext = [int]$m0.'max-context'
        gpu        = "$($m0.gpu)"
        vision     = "$($m0.vision)"
        maxRunning = "$($m0.'max-running')"
        pleIo      = "$($m0.'ple-io')"   # validated as present; the A/B arm overrides it
    }
}

# ---- setup guards (exit 2) ---------------------------------------------------
try { $PresetCfg = Read-SwiftPreset $Preset }
catch { Write-Host "STATUS: SETUP FAILED - $($_.Exception.Message)"; exit 2 }
if (-not $Model) { $Model = $PresetCfg.model }
if (-not $Kv) { $Kv = $PresetCfg.kv }
if (-not $Drafter) { $Drafter = $PresetCfg.drafter }
if ($Spec -lt 0) { $Spec = $PresetCfg.spec }
$Model = [IO.Path]::GetFullPath($Model)
if (-not (Test-Path -LiteralPath $Model)) {
    Write-Host "STATUS: BLOCKED - model not found: $Model (identity from preset $Preset; USER VERIFICATION PENDING until scripts\verify-model.ps1 passes)"
    exit 2
}
if (-not (Test-Path -LiteralPath $Bench)) {
    Write-Host "STATUS: BLOCKED - bench binary not found: $Bench (build first: cmake --workflow --preset qwen4-5070)"
    exit 2
}
if (-not $Contexts -or $Contexts.Count -eq 0) { $Contexts = @(8192) }
foreach ($c in $Contexts) {
    if ($c -le 0) { Write-Host "STATUS: SETUP FAILED - context $c is not positive"; exit 2 }
    if ($c -gt $PresetCfg.maxContext) {
        Write-Host "STATUS: SETUP FAILED - context $c exceeds preset max-context $($PresetCfg.maxContext) ($Preset); raise it in the preset first"
        exit 2
    }
}

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$runRoot = Join-Path $OutRoot "$stamp-pleab"
$n = 1
while (Test-Path -LiteralPath $runRoot) { $runRoot = Join-Path $OutRoot ("{0}-pleab-{1}" -f $stamp, $n); $n++ }
New-Item -ItemType Directory -Force -Path $runRoot | Out-Null

# ---- metric availability probe (recorded; drives UNAVAILABLE, never 0) -------
function Probe-Counter([string]$path) {
    try { $null = Get-Counter -Counter $path -ErrorAction Stop; return $true } catch { return $false }
}
$script:HasPageReads = Probe-Counter '\Memory\Page Reads/sec'
$script:HasPagesInput = (-not $script:HasPageReads) -and (Probe-Counter '\Memory\Pages Input/sec')
$script:HasDiskTotal = Probe-Counter '\PhysicalDisk(_Total)\Bytes Read/sec'
$script:HasDiskAny = (-not $script:HasDiskTotal) -and (Probe-Counter '\PhysicalDisk(*)\Bytes Read/sec')
$script:HasNvidia = [bool](Get-Command nvidia-smi -ErrorAction SilentlyContinue)
$MetricProbe = @{
    process_tree_cim        = "Win32_Process (locale-free; expected on Windows)"
    process_page_faults_cim = "Win32_PerfRawData_PerfProc_Process (locale-free; probed at run time)"
    system_memory_cim       = "Win32_OperatingSystem (locale-free)"
    system_page_reads       = if ($script:HasPageReads) { '\Memory\Page Reads/sec' } elseif ($script:HasPagesInput) { 'FALLBACK \Memory\Pages Input/sec' } else { 'UNAVAILABLE (localized names?)' }
    system_disk_read        = if ($script:HasDiskTotal) { '\PhysicalDisk(_Total)\Bytes Read/sec' } elseif ($script:HasDiskAny) { 'FALLBACK \PhysicalDisk(*)\Bytes Read/sec' } else { 'UNAVAILABLE (localized names?)' }
    gpu_nvidia_smi          = if ($script:HasNvidia) { 'available' } else { 'UNAVAILABLE (nvidia-smi not found)' }
}
$MetricProbe.GetEnumerator() | ForEach-Object { "metric-probe: $($_.Key) = $($_.Value)" } | Out-File -Encoding utf8 (Join-Path $runRoot "metric-probe.txt")

# ---- culture-invariant CSV helpers ------------------------------------------
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
function Csv-Escape([string]$s) {
    if ($null -eq $s) { return "" }
    if ($s -match '[",\r\n]') { return '"' + ($s -replace '"', '""') + '"' }
    return $s
}
function Parse-InvNum([string]$v) {
    try { return [double]::Parse($v, [Globalization.CultureInfo]::InvariantCulture) } catch { }
    try { return [double]::Parse($v, [Globalization.CultureInfo]::CurrentCulture) } catch { return $null }
}
function Format-Inv([double]$v, [string]$fmt) { return $v.ToString($fmt, [Globalization.CultureInfo]::InvariantCulture) }

# ---- sampler -----------------------------------------------------------------
$SampleHeader = "timestamp,run_tag,mode,process_count,process_working_set_bytes,process_private_bytes,process_page_faults_total,system_commit_used_bytes,system_available_ram_bytes,system_page_reads_per_sec,disk_read_bytes_per_sec_system,gpu_mem_used_mib,gpu_util_percent"

function Start-RunSampler([string]$RootPid, [string]$CsvPath, [string]$Tag, [string]$Mode, [string]$Header) {
    $probePageReads = $script:HasPageReads; $probePagesInput = $script:HasPagesInput
    $probeDiskTotal = $script:HasDiskTotal; $probeDiskAny = $script:HasDiskAny
    $probeNvidia = $script:HasNvidia
    # $Header is passed explicitly: a Start-Job runs in its own process and sees NO caller
    # variables - reading $SampleHeader inside the job would write an empty header line.
    Start-Job -ScriptBlock {
        param($RootPid, $CsvPath, $Tag, $Mode, $Header, $pPageReads, $pPagesInput, $pDiskTotal, $pDiskAny, $pNvidia)
        $Header | Out-File -Encoding ascii $CsvPath
        if ($env:PLE_TEST_SAMPLER_FAIL) { throw "forced sampler failure (PLE_TEST_SAMPLER_FAIL test hook)" }
        if ($env:PLE_TEST_SAMPLE_ROWS) {
            # test hook: synthetic rows with real numbers so culture-invariant CSV formatting is
            # exercised without Windows counters (regression test for locale-safe serialization)
            for ($k = 0; $k -lt 3; $k++) {
                $ts2 = (Get-Date).ToString("o")
                "$ts2,$Tag,$Mode,1,1234567,7654321,1000,999999,888888,0.123,1234.5,512,37" | Out-File -Append -Encoding ascii $CsvPath
                Start-Sleep -Seconds 1
            }
            return
        }
        $U = "UNAVAILABLE"
        $pfPrev = $null
        $deadline = (Get-Date).AddHours(3)
        while ((Get-Date) -lt $deadline) {
            $ts = (Get-Date).ToString("o")
            $ws = $U; $priv = $U; $pf = $U; $cnt = $U
            # process tree of this run (locale-free CIM)
            try {
                $all = Get-CimInstance -ClassName Win32_Process -ErrorAction Stop
                $ids = New-Object System.Collections.Generic.HashSet[int]
                [void]$ids.Add([int]$RootPid)
                $byParent = @{}
                foreach ($p in $all) { if (-not $byParent.ContainsKey([int]$p.ParentProcessId)) { $byParent[[int]$p.ParentProcessId] = @() }; $byParent[[int]$p.ParentProcessId] += $p }
                $queue = New-Object System.Collections.Generic.Queue[int]
                $queue.Enqueue([int]$RootPid)
                while ($queue.Count -gt 0) {
                    $cur = $queue.Dequeue()
                    if ($byParent.ContainsKey($cur)) { foreach ($c in $byParent[$cur]) { if ($ids.Add([int]$c.ProcessId)) { $queue.Enqueue([int]$c.ProcessId) } } }
                }
                $sumWs = [int64]0; $sumPriv = [int64]0; $n = 0
                foreach ($p in $all) { if ($ids.Contains([int]$p.ProcessId)) { $sumWs += [int64]$p.WorkingSetSize; $sumPriv += [int64]$p.PrivatePageCount; $n++ } }
                if ($n -gt 0) { $ws = "$sumWs"; $priv = "$sumPriv"; $cnt = "$n" } else { $cnt = "0" }
                # cumulative page faults for the tree
                try {
                    $perf = Get-CimInstance -ClassName Win32_PerfRawData_PerfProc_Process -ErrorAction Stop
                    $sumPf = [int64]0; $found = $false
                    foreach ($p in $perf) { if ($ids.Contains([int]$p.IDProcess)) { $sumPf += [int64]$p.PageFaults; $found = $true } }
                    if ($found) { $pf = "$sumPf" }
                } catch { $pf = $U }
            } catch { $cnt = $U }
            # system memory (locale-free CIM)
            $commit = $U; $avail = $U
            try {
                $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
                $commit = "$(([int64]$os.TotalVirtualMemorySize - [int64]$os.FreeVirtualMemory) * 1024)"
                $avail = "$([int64]$os.FreePhysicalMemory * 1024)"
            } catch { }
            # hard-fault proxy + disk (English Get-Counter; documented fallbacks; else UNAVAILABLE).
            # Doubles are formatted with InvariantCulture: a comma-decimal locale must not break CSV.
            $pageReads = $U
            if ($pPageReads) { try { $c = (Get-Counter -Counter '\Memory\Page Reads/sec' -ErrorAction Stop).CounterSamples[0]; $pageReads = ([math]::Round($c.CookedValue, 3)).ToString([Globalization.CultureInfo]::InvariantCulture) } catch { } }
            elseif ($pPagesInput) { try { $c = (Get-Counter -Counter '\Memory\Pages Input/sec' -ErrorAction Stop).CounterSamples[0]; $pageReads = ([math]::Round($c.CookedValue, 3)).ToString([Globalization.CultureInfo]::InvariantCulture) } catch { } }
            $disk = $U
            if ($pDiskTotal) { try { $c = (Get-Counter -Counter '\PhysicalDisk(_Total)\Bytes Read/sec' -ErrorAction Stop).CounterSamples[0]; $disk = ([math]::Round($c.CookedValue, 1)).ToString([Globalization.CultureInfo]::InvariantCulture) } catch { } }
            elseif ($pDiskAny) {
                try {
                    $s = (Get-Counter -Counter '\PhysicalDisk(*)\Bytes Read/sec' -ErrorAction Stop).CounterSamples |
                         Where-Object { $_.InstanceName -ne '_total' } | ForEach-Object { $_.CookedValue }
                    if ($null -ne $s) { $disk = ([math]::Round(($s | Measure-Object -Sum).Sum, 1)).ToString([Globalization.CultureInfo]::InvariantCulture) }
                } catch { }
            }
            $gm = $U; $gu = $U
            if ($pNvidia) {
                try {
                    $line = (& nvidia-smi --query-gpu=memory.used,utilization.gpu --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
                    if ($line) { $parts = $line -split ','; if ($parts.Count -ge 2) { $gm = $parts[0].Trim(); $gu = $parts[1].Trim() } }
                } catch { }
            }
            "$ts,$Tag,$Mode,$cnt,$ws,$priv,$pf,$commit,$avail,$pageReads,$disk,$gm,$gu" | Out-File -Append -Encoding ascii $CsvPath
            Start-Sleep -Seconds 1
        }
    } -ArgumentList $RootPid, $CsvPath, $Tag, $Mode, $Header, $probePageReads, $probePagesInput, $probeDiskTotal, $probeDiskAny, $probeNvidia
}

function Get-NumericPeak([string]$csvPath, [string]$col) {
    if (-not (Test-Path -LiteralPath $csvPath)) { return "UNAVAILABLE" }
    $vals = @()
    Import-Csv -LiteralPath $csvPath | ForEach-Object {
        $v = $_.$col
        if ($v -and $v -ne "UNAVAILABLE" -and $v -ne "") { $x = Parse-InvNum $v; if ($null -ne $x) { $vals += $x } }
    }
    if ($vals.Count -eq 0) { return "UNAVAILABLE" }
    return Format-Inv (($vals | Measure-Object -Maximum).Maximum) "F1"
}
function Get-NumericMin([string]$csvPath, [string]$col) {
    if (-not (Test-Path -LiteralPath $csvPath)) { return "UNAVAILABLE" }
    $vals = @()
    Import-Csv -LiteralPath $csvPath | ForEach-Object {
        $v = $_.$col
        if ($v -and $v -ne "UNAVAILABLE" -and $v -ne "") { $x = Parse-InvNum $v; if ($null -ne $x) { $vals += $x } }
    }
    if ($vals.Count -eq 0) { return "UNAVAILABLE" }
    return Format-Inv (($vals | Measure-Object -Minimum).Minimum) "F1"
}
function Get-CounterDelta([string]$csvPath, [string]$col) {
    if (-not (Test-Path -LiteralPath $csvPath)) { return "UNAVAILABLE" }
    $vals = @()
    Import-Csv -LiteralPath $csvPath | ForEach-Object {
        $v = $_.$col
        if ($v -and $v -ne "UNAVAILABLE" -and $v -ne "") { $x = Parse-InvNum $v; if ($null -ne $x) { $vals += $x } }
    }
    if ($vals.Count -lt 2) { return "UNAVAILABLE" }
    return Format-Inv ($vals[-1] - $vals[0]) "F0"
}
function Parse-BenchText([string]$path) {
    # Parses the REAL basalt-bench stdout printed by src/program/bench_sessions.cpp:
    #   decode : "  run N <name:> X.X tok/s, Y tokens"  (line 287, %.1f / %lld)
    #   prefill: "  run N ppD D tokens, E t/s engine, W t/s wall" (line 315, %.0f / %.0f)
    # Everything else (build header, md report table) is ignored. Rules:
    #   * a line that STARTS with "run" but matches neither format, or stdout without a
    #     single run line -> every metric PARSE_FAILED and ok=$false: an unsupported
    #     format is never reported as a successful measurement;
    #   * a metric whose line is absent -> NOT_PARSED (never 0, never a guess);
    #   * ttft_ms: the text output has no TTFT line (first_token_s exists only in -o json),
    #     so it stays UNAVAILABLE unless a strict "ttft N ms" line is actually present;
    #   * decode_tps = AGGREGATE total decode tokens / total decode time (each run line
    #     contributes tokens/tok_s seconds) - NOT a mean of fixture speeds;
    #   * decode_conv_tps / decode_struct_tps / decode_prose_tps = each fixture's own
    #     tok/s, mean over that fixture's run lines (the bench report's per-test mean);
    #   * a decode line with tok/s <= 0 is an INVALID value -> PARSE_FAILED (it would
    #     poison the aggregate division with NaN/infinity);
    #   * prefill_engine_tps / prefill_wall_tps = means over prefill lines, engine and
    #     wall kept SEPARATE; gen_tokens = SUM of decode tokens; numbers formatted with
    #     InvariantCulture (dot decimal), never the locale's separator.
    $r = @{ ok = $false; ttft = "UNAVAILABLE"; pf_engine = "NOT_PARSED"; pf_wall = "NOT_PARSED";
            decode = "NOT_PARSED"; conv = "NOT_PARSED"; struct = "NOT_PARSED"; prose = "NOT_PARSED";
            gen = "NOT_PARSED" }
    if (-not (Test-Path -LiteralPath $path)) { return $r }
    $t = Get-Content -LiteralPath $path -Raw -ErrorAction SilentlyContinue
    if ([string]::IsNullOrEmpty($t)) { return $r }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $rePf = [regex]'^\s*run\s+(\d+)\s+pp(\d+)\s+(\d+)\s+tokens,\s*([0-9]+(?:\.[0-9]+)?)\s+t/s engine,\s*([0-9]+(?:\.[0-9]+)?)\s+t/s wall\s*$'
    $reDec = [regex]'^\s*run\s+(\d+)\s+([A-Za-z][A-Za-z0-9_]*)\s+([0-9]+(?:\.[0-9]+)?)\s+tok/s,\s*([0-9]+)\s+tokens\s*$'
    $reTtft = [regex]'^\s*ttft\s+([0-9]+(?:\.[0-9]+)?)\s+ms\s*$'
    $reRun = [regex]'^\s*run\b'
    $byName = @{}                 # fixture name -> List[double] of its tok/s values
    $dtok = [long]0
    $dtime = 0.0                  # total decode seconds: sum of tokens/tok_s per run line
    $dcount = 0
    $pe = New-Object System.Collections.Generic.List[double]
    $pw = New-Object System.Collections.Generic.List[double]
    $runSeen = 0; $bad = $false
    foreach ($ln in ($t -split "`r?`n")) {
        $mT = $reTtft.Match($ln)
        if ($mT.Success) { $r.ttft = $mT.Groups[1].Value; continue }
        if (-not $reRun.IsMatch($ln)) { continue }
        $runSeen++
        $m = $rePf.Match($ln)
        if ($m.Success) {
            [void]$pe.Add([double]::Parse($m.Groups[4].Value, $inv))
            [void]$pw.Add([double]::Parse($m.Groups[5].Value, $inv))
            continue
        }
        $m = $reDec.Match($ln)
        if ($m.Success) {
            $tps = [double]::Parse($m.Groups[3].Value, $inv)
            $tok = [long]::Parse($m.Groups[4].Value, $inv)
            if ($tps -le 0) { $bad = $true; continue }   # invalid value: would poison the division
            $fname = $m.Groups[2].Value
            if (-not $byName.ContainsKey($fname)) { $byName[$fname] = New-Object System.Collections.Generic.List[double] }
            [void]$byName[$fname].Add($tps)
            $dtok += $tok
            $dtime += ($tok / $tps)
            $dcount++
            continue
        }
        $bad = $true    # a "run ..." line in a format this parser does not know
    }
    if ($dcount -gt 0 -and $dtime -le 0) { $bad = $true }   # every run had 0 tokens: no aggregate
    if ($runSeen -eq 0 -or $bad) {
        foreach ($k in @("decode", "gen", "pf_engine", "pf_wall", "conv", "struct", "prose")) { $r[$k] = "PARSE_FAILED" }
        return $r
    }
    $r.ok = $true
    if ($dcount -gt 0) {
        $r.decode = Format-Inv ($dtok / $dtime) "F1"      # aggregate: total tokens / total time
        $r.gen = $dtok.ToString($inv)
        foreach ($fn in @("conv", "struct", "prose")) {
            if ($byName.ContainsKey($fn) -and $byName[$fn].Count -gt 0) {
                $sum = 0.0; foreach ($v in $byName[$fn]) { $sum += $v }
                $r[$fn] = Format-Inv ($sum / $byName[$fn].Count) "F1"
            }
        }
    }
    if ($pe.Count -gt 0) {
        $se = 0.0; foreach ($v in $pe) { $se += $v }
        $sw = 0.0; foreach ($v in $pw) { $sw += $v }
        $r.pf_engine = Format-Inv ($se / $pe.Count) "F1"
        $r.pf_wall = Format-Inv ($sw / $pw.Count) "F1"
    }
    return $r
}

# ---- per-run invocation ------------------------------------------------------
$script:Failures = 0
$script:Rows = New-Object System.Collections.Generic.List[string]
$runIndex = 0

function Invoke-OneRun([int]$pair, [int]$orderInPair, [string]$mode, [int]$ctx) {
    $script:runIndex++
    $tag = "c{0}-p{1}-{2}" -f $ctx, $pair, $mode
    $stdout = Join-Path $runRoot "$tag.stdout.log"
    $stderr = Join-Path $runRoot "$tag.stderr.log"
    $cmdFile = Join-Path $runRoot "$tag.command.txt"
    $samples = Join-Path $runRoot "$tag.samples.csv"
    $logsDir = Join-Path $runRoot "logs\$tag"
    New-Item -ItemType Directory -Force -Path $logsDir | Out-Null

    # preset-driven parameters, passed explicitly (no implicit engine defaults):
    # model, gpu, kv, max-context, drafter, spec, vision, max-running all come from
    # presets/qwen4-5070.json; --ple-io is the A/B variable (the $mode arm of the pair).
    # -p $ctx runs the REAL prefill length of this point (the bench prints run N pp<ctx>
    # ...) next to --max-context $ctx; -t keeps the fixed decode set conv,struct,prose.
    # No generation-length flag: the bench's decode length is its per-fixture kDecode
    # (bench_common.hpp:114); the ACTUAL generated tokens are recorded per run in
    # runs.csv gen_tokens (code review fix #2 - the old --max-new was an engine flag
    # that never reached the bench's decode requests: bench_main.cpp does not parse it).
    $argList = @("--model", $Model, "--gpu", $PresetCfg.gpu, "--kv", $Kv, "--drafter", $Drafter,
                 "--ple-io", $mode, "--max-context", "$ctx", "--vision", $PresetCfg.vision,
                 "--max-running", $PresetCfg.maxRunning, "--spec", "$Spec",
                 "-p", "$ctx", "-t", "conv,struct,prose")
    if ($Seed -gt 0) { $argList += @("--seed", "$Seed") }
    if ($ExtraBenchArgs) { $argList += $ExtraBenchArgs }
    $argList += @("--logs", $logsDir)

    # Start-Process -ArgumentList joins its elements with spaces WITHOUT quoting them, so an array
    # would split any token containing spaces. Build one pre-quoted command-line string instead
    # (same rules CommandLineToArgvW / .NET's argument parser apply).
    $argLine = ($argList | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    ("{0} 2> `"$stderr`" 1> `"$stdout`"" -f (@($Bench) | ForEach-Object { if ($_ -match '[\s"]') { '"' + $_ + '"' } else { $_ } }) + ' ' + $argLine) | Out-File -Encoding utf8 $cmdFile

    $cacheState = if ($script:runIndex -eq 1) { "first-run (OS file cache state UNKNOWN; least warm of the experiment)" }
                  else { "repeat-run (OS file cache likely warm from earlier runs)" }

    Write-Host "--- $tag ($cacheState) ---"
    $proc = Start-Process -FilePath $Bench -ArgumentList $argLine `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru -NoNewWindow
    $sampler = Start-RunSampler -RootPid $proc.Id -CsvPath $samples -Tag $tag -Mode $mode -Header $SampleHeader
    $samplerOk = "OK"
    Wait-Process -Id $proc.Id -ErrorAction SilentlyContinue
    $exitCode = $proc.ExitCode
    if ($null -eq $exitCode) { try { $exitCode = (Get-Process -Id $proc.Id -ErrorAction Stop).ExitCode } catch { $exitCode = -1 } }
    Start-Sleep -Seconds 2   # let one more sample land
    if ($sampler) {
        $jobErrors = @()
        Stop-Job $sampler -ErrorAction SilentlyContinue
        $sout = Receive-Job $sampler -ErrorAction SilentlyContinue -ErrorVariable +jobErrors
        if ($sout) { $sout | Out-File -Append -Encoding utf8 (Join-Path $runRoot "sampler-errors.log") }
        if ($jobErrors) {
            $jobErrors | ForEach-Object { "$_" } | Out-File -Append -Encoding utf8 (Join-Path $runRoot "sampler-errors.log")
            $samplerOk = "SAMPLER_FAILED"
        }
        Remove-Job $sampler -Force -ErrorAction SilentlyContinue
    } else {
        $samplerOk = "SAMPLER_FAILED"
    }
    # the sampler's own output must be a real CSV: exact header + at least one data row
    if ($samplerOk -eq "OK") {
        if (-not (Test-Path -LiteralPath $samples)) {
            $samplerOk = "SAMPLER_FAILED"
        } else {
            $firstLine = Get-Content -LiteralPath $samples -TotalCount 1
            $lineCount = @(Get-Content -LiteralPath $samples).Count
            if ($firstLine -ne $SampleHeader -or $lineCount -lt 2) {
                "sampler CSV invalid: header match=$($firstLine -eq $SampleHeader) data rows=$([math]::Max($lineCount - 1, 0))" |
                    Out-File -Append -Encoding utf8 (Join-Path $runRoot "sampler-errors.log")
                $samplerOk = "SAMPLER_FAILED"
            }
        }
    }

    $stdoutBytes = 0
    if (Test-Path -LiteralPath $stdout) { $stdoutBytes = (Get-Item -LiteralPath $stdout).Length }
    $p = Parse-BenchText $stdout
    # status precedence: real run failure > empty output > unparsable stdout (PARSE_FAILED,
    # never a successful measurement) > sampler/measurement problem > OK.
    # A sampler failure is NEVER reported as OK (review: MEASUREMENT_INCOMPLETE).
    $status = "OK"
    if ($exitCode -ne 0) { $status = "FAILED_EXIT_$exitCode" }
    elseif ($stdoutBytes -eq 0) { $status = "FAILED_EMPTY_OUTPUT" }
    elseif (-not $p.ok) { $status = "PARSE_FAILED" }
    elseif ($samplerOk -ne "OK") { $status = "MEASUREMENT_INCOMPLETE" }
    if ($status -ne "OK") { $script:Failures++ }

    $row = ("{0},{1},{2},{3},{4},{5},{6},{7},{8},{9},{10},{11},{12},{13},{14},{15},{16},{17},{18},{19},{20},{21},{22},{23},{24},{25},{26},{27}" -f `
        $pair, $orderInPair, $mode, $ctx, (Csv-Escape $tag), "fresh-process", (Csv-Escape $cacheState), $exitCode, (Csv-Escape $status), `
        $p.ttft, $p.pf_engine, $p.pf_wall, $p.decode, $p.conv, $p.struct, $p.prose, $p.gen, `
        (Get-NumericPeak $samples 'process_working_set_bytes'), `
        (Get-NumericPeak $samples 'process_private_bytes'), `
        (Get-CounterDelta $samples 'process_page_faults_total'), `
        (Get-NumericPeak $samples 'system_commit_used_bytes'), `
        (Get-NumericMin $samples 'system_available_ram_bytes'), `
        (Get-NumericPeak $samples 'system_page_reads_per_sec'), `
        (Get-NumericPeak $samples 'disk_read_bytes_per_sec_system'), `
        (Get-NumericPeak $samples 'gpu_mem_used_mib'), `
        (Get-NumericPeak $samples 'gpu_util_percent'), `
        (Csv-Escape $samplerOk), (Csv-Escape $stdout))
    $script:Rows.Add($row)
    Write-Host "    status=$status exit=$exitCode sampler=$samplerOk"
}

# ---- balanced paired experiment (per context) --------------------------------
# contexts outer, pair i odd -> direct,ram ; pair i even -> ram,direct. Never concurrent.
foreach ($ctx in $Contexts) {
    for ($pair = 1; $pair -le $Pairs; $pair++) {
        $order = if ($pair % 2 -eq 1) { @("direct", "ram") } else { @("ram", "direct") }
        for ($k = 0; $k -lt $order.Count; $k++) { Invoke-OneRun $pair ($k + 1) $order[$k] $ctx }
    }
}

# ---- outputs -----------------------------------------------------------------
$runsCsv = Join-Path $runRoot "runs.csv"
"pair,pair_order_in_pair,mode,max_context,run_tag,process_state,cache_state,exit_code,status,ttft_ms,prefill_engine_tps,prefill_wall_tps,decode_tps,decode_conv_tps,decode_struct_tps,decode_prose_tps,gen_tokens,process_working_set_bytes_peak,process_private_bytes_peak,process_page_faults_delta,system_commit_used_bytes_peak,system_available_ram_bytes_min,system_page_reads_per_sec_peak,disk_read_bytes_per_sec_system_peak,gpu_mem_used_mib_peak,gpu_util_percent_peak,sampler,stdout_path" |
    Out-File -Encoding ascii $runsCsv
$script:Rows | ForEach-Object { $_ | Out-File -Append -Encoding ascii $runsCsv }

$ctxList = ($Contexts -join ", ")
$summary = Join-Path $runRoot "summary.md"
@(
    "# PLE A/B experiment $stamp",
    "",
    "- model: ``$Model``",
    "- preset: ``$Preset`` (single source of kv/drafter/spec/model; identity source unless -Model given)",
    "- preset parameters passed explicitly: --gpu $($PresetCfg.gpu) --kv $Kv --drafter $Drafter --spec $Spec --vision $($PresetCfg.vision) --max-running $($PresetCfg.maxRunning) (no implicit engine defaults); --ple-io is the A/B variable (both arms passed explicitly)",
    "- bench: ``$Bench``",
    "- contexts: $ctxList (each <= preset max-context $($PresetCfg.maxContext)); --seed $Seed (identical in both modes; only --ple-io differs)",
    "- generation length: the bench's per-fixture kDecode (bench_common.hpp:114: conv 1200, struct 8192, prose 1200 tokens) - no CLI length flag exists for the bench; the ACTUAL generated token count of every run is recorded in runs.csv `gen_tokens` (NOT_PARSED when the output lacks the run lines)",
    "- ordering: balanced pairs PER CONTEXT (odd pairs direct->ram, even pairs ram->direct); one process at a time",
    "- process state: every run is a fresh process; OS file-cache state is NOT controlled and NEVER called cold",
    "- metric probe:",
    ($MetricProbe.GetEnumerator() | ForEach-Object { "  - $($_.Key): $($_.Value)" }),
    "- runs: $($script:Rows.Count), failures: $($script:Failures)",
    "- files: runs.csv, ``*.samples.csv`` (1 Hz), ``*.stdout.log``, ``*.stderr.log``, ``*.command.txt``, ``logs\`` (engine logs via --logs)",
    "- values: UNAVAILABLE = no real source for this metric on this run (ttft_ms: bench text output has no TTFT line); NOT_PARSED = the metric's line is absent from output; PARSE_FAILED = stdout has no recognizable bench run lines (or a malformed one) - never a successful measurement; 0 = real measured zero. They are never interchanged.",
    "- prefill length: each point runs -p $ctx (the real 'run N pp<ctx> ...' line) next to --max-context $ctx; decode set fixed by -t conv,struct,prose",
    "- bench metrics from stdout: decode_tps = AGGREGATE total decode tokens / total decode time over 'run N <name> X tok/s, Y tokens' (bench_sessions.cpp:287) - NOT a mean; decode_conv_tps / decode_struct_tps / decode_prose_tps = each fixture's own tok/s (mean over its runs); prefill_engine_tps / prefill_wall_tps = means over 'run N ppD D tokens, E t/s engine, W t/s wall' (:315), engine and wall kept SEPARATE; gen_tokens = sum of decode tokens; all InvariantCulture (dot decimal).",
    "- status MEASUREMENT_INCOMPLETE = the sampler job failed or its CSV is invalid: the run's counters are unusable and the experiment exits nonzero; it is never reported as OK.",
    "- status PARSE_FAILED = bench stdout format not recognized (unsupported or changed output): metrics unusable, the experiment exits nonzero; it is never reported as OK.",
    "- CSV numbers are InvariantCulture (dot decimal) regardless of the Windows display locale.",
    "",
    "Status of the measurements: MEASURED only for the rows in runs.csv of THIS directory; compare medians per mode, keep failures visible."
) | Out-File -Encoding utf8 $summary

Write-Host ""
Write-Host "Experiment dir: $runRoot"
Write-Host "Runs: $($script:Rows.Count)  Failures: $script:Failures"
if ($script:Failures -gt 0) {
    Write-Host "STATUS: FAILED - $script:Failures required run(s) failed; see runs.csv and *.stderr.log"
    exit 1
}
Write-Host "STATUS: OK - all runs exited 0 with non-empty output and valid sampler CSVs; inspect runs.csv before any conclusion."
exit 0
