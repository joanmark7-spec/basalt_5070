# scripts\ple-ab.ps1 - Stage 2: mandatory PLE IQ4_NL Direct vs RAM A/B harness.
# Sequential GPU runs only; identical parameters in both branches; raw logs preserved.
# Uses ONLY existing runtime flags (--ple-io direct|ram confirmed in src/models/qwen4exp/cli/options.cpp:78).
# Does NOT modify PLE source. If the model is missing it exits BLOCKED - no substitute model, no fake results.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\ple-ab.ps1 -Model models\Swift-Qwen4-35B-A3B-NVFP4.basalt
# Metrics collected per run: engine/bench raw output, VRAM+GPU util (nvidia-smi 1 s), RAM/commit/page-faults/
# disk-read (Get-Counter 1 s). TTFT/prefill/decode are parsed from raw output when present (regex best-effort;
# unparsed fields stay "SEE_RAW"). Cold = first runs of a fresh process; warm = subsequent runs. Windows file
# cache is NOT cleared destructively - cold here means process-cold, documented as such.
param(
    [Parameter(Mandatory=$true)][string]$Model,
    [string]$Bench = "bin\basalt-bench.exe",
    [string]$OutRoot = "bench-results\ple-ab",
    [int]$Context = 8192,
    [int]$MaxNew = 512,
    [int]$ColdRuns = 3,
    [int]$WarmRuns = 5,
    [string]$ExtraBenchArgs = ""
)
$ErrorActionPreference = "Continue"
if (-not (Test-Path -LiteralPath $Model)) {
    Write-Host "STATUS: BLOCKED - model not found: $Model (USER VERIFICATION PENDING until scripts\verify-model.ps1 passes)"
    exit 2
}
if (-not (Test-Path -LiteralPath $Bench)) {
    Write-Host "STATUS: BLOCKED - bench binary not found: $Bench (build first: cmake --workflow --preset qwen4-5070)"
    exit 2
}
New-Item -ItemType Directory -Force -Path $OutRoot | Out-Null
$csv = Join-Path $OutRoot "results.csv"
"mode,run,kind,ttft_ms,prefill_tps,decode_tps,vram_peak_mb,ram_peak_mb,commit_peak_mb,pages_input_peak,disk_read_mb_peak,raw_log,sampler_csv" | Out-File -Encoding ascii $csv

function Start-Sampler([string]$Tag) {
    $csvPath = Join-Path $OutRoot "$Tag-sampler.csv"
    $job = Start-Job -ScriptBlock {
        param($csvPath)
        "timestamp,gpu_mem_mb,gpu_util,ram_ws_mb,commit_mb,pages_input_per_s,disk_read_bps" | Out-File -Encoding ascii $csvPath
        $deadline = (Get-Date).AddHours(2)
        while ((Get-Date) -lt $deadline) {
            $ts = (Get-Date).ToString("o")
            $gpu = (& nvidia-smi --query-gpu=memory.used,utilization.gpu --format=csv,noheader,nounits 2>$null) -split ',' | ForEach-Object { $_.Trim() }
            $gm = if ($gpu.Count -ge 2) { $gpu[0] } else { "NA" }
            $gu = if ($gpu.Count -ge 2) { $gpu[1] } else { "NA" }
            $counters = @()
            try {
                $counters = (Get-Counter -Counter "\Memory\Working Set","\Memory\Committed Bytes","\Memory\Pages Input/sec","\PhysicalDisk(_Total)\Bytes Read/sec" -ErrorAction Stop).CounterSamples
            } catch { }
            $ws = ($counters | Where-Object {$_.Path -like "*Working Set*"} | Select-Object -First 1).CookedValue
            $cm = ($counters | Where-Object {$_.Path -like "*Committed Bytes*"} | Select-Object -First 1).CookedValue
            $pf = ($counters | Where-Object {$_.Path -like "*Pages Input*"} | Select-Object -First 1).CookedValue
            $dr = ($counters | Where-Object {$_.Path -like "*Bytes Read*"} | Select-Object -First 1).CookedValue
            "$ts,$gm,$gu,$([math]::Round(($ws|ForEach-Object {$_})/1MB,1)),$([math]::Round(($cm|ForEach-Object {$_})/1MB,1)),$pf,$dr" | Out-File -Append -Encoding ascii $csvPath
            Start-Sleep -Seconds 1
        }
    } -ArgumentList $csvPath
    return $job
}
function Stop-Sampler($job) {
    if ($job) { Stop-Job $job -ErrorAction SilentlyContinue; Receive-Job $job -ErrorAction SilentlyContinue | Out-Null; Remove-Job $job -Force -ErrorAction SilentlyContinue }
}
function Get-Peak([string]$csvPath, [string]$col) {
    if (-not (Test-Path $csvPath)) { return "NA" }
    $vals = Import-Csv $csvPath | ForEach-Object { $v = $_.$col; if ($v -and $v -ne "NA" -and $v -ne "") { [double]$v } }
    if ($vals) { return ($vals | Measure-Object -Maximum).Maximum } else { return "NA" }
}
function Parse-Run([string]$rawLog) {
    $t = Get-Content -LiteralPath $rawLog -Raw -ErrorAction SilentlyContinue
    $ttft = "SEE_RAW"; $pf = "SEE_RAW"; $dc = "SEE_RAW"
    if ($t) {
        $m = [regex]::Matches($t, "(?i)ttft[^0-9]{0,20}([0-9]+(?:\.[0-9]+)?)")
        if ($m.Count -gt 0) { $ttft = $m[$m.Count-1].Groups[1].Value }
        $m = [regex]::Matches($t, "(?i)prefill[^0-9]{0,20}([0-9]+(?:\.[0-9]+)?)\s*tok")
        if ($m.Count -gt 0) { $pf = $m[$m.Count-1].Groups[1].Value }
        $m = [regex]::Matches($t, "(?i)decode[^0-9]{0,20}([0-9]+(?:\.[0-9]+)?)\s*tok")
        if ($m.Count -gt 0) { $dc = $m[$m.Count-1].Groups[1].Value }
    }
    return @($ttft, $pf, $dc)
}
function Invoke-OneRun([string]$mode, [int]$run, [string]$kind) {
    $tag = "{0}-{1}-{2}" -f $mode, $kind, $run
    $rawLog = Join-Path $OutRoot "$tag.raw.log"
    $samplerCsv = Join-Path $OutRoot "$tag-sampler.csv"
    Write-Host "--- $tag ---"
    $sampler = Start-Sampler $tag
    $args = @("--model", $Model, "--kv", "int8", "--ple-io", $mode, "--max-context", "$Context", "--max-new", "$MaxNew", "--spec", "8")
    if ($ExtraBenchArgs) { $args += ($ExtraBenchArgs -split ' ') }
    & $Bench @args 2>&1 | Tee-Object -FilePath $rawLog | Out-Null
    $code = $LASTEXITCODE
    Start-Sleep -Seconds 2
    Stop-Sampler $sampler
    $p = Parse-Run $rawLog
    $row = "$mode,$run,$kind,$($p[0]),$($p[1]),$($p[2]),$(Get-Peak $samplerCsv 'gpu_mem_mb'),$(Get-Peak $samplerCsv 'ram_ws_mb'),$(Get-Peak $samplerCsv 'commit_mb'),$(Get-Peak $samplerCsv 'pages_input_per_s'),$(Get-Peak $samplerCsv 'disk_read_bps'),$rawLog,$samplerCsv,exit=$code"
    $row | Out-File -Append -Encoding ascii $csv
    Write-Host "    -> $row"
}

Write-Host "=== PLE A/B: identical params, sequential runs, no cache destruction ==="
foreach ($mode in @("direct", "ram")) {
    Write-Host "===== MODE: $mode ====="
    for ($i = 1; $i -le $ColdRuns; $i++) { Invoke-OneRun $mode $i "cold" }
    for ($i = 1; $i -le $WarmRuns; $i++) { Invoke-OneRun $mode $i "warm" }
}
Write-Host "DONE. Results: $csv ; raw logs: $OutRoot\*.raw.log"
Write-Host "Status of measurements: MEASURED only after you inspect these logs; report medians + spread, both cache kinds separately."
