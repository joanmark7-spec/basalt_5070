<#
windows-rtx5070-validation.ps1 - read-only inventory (Check), fixed-duration telemetry
(Sample), and the benchmark path (Benchmark -Preflight / -Run) for the RTX 5070 host.
PowerShell 7.

Execution model (corrective fix pass): B1-B7 are STANDALONE `basalt-bench.exe`
runs launched by `scripts/bench-5070.bat` (BASELINE.md section 2 points at that
bat; the bat invokes %BENCH% directly). There is NO HTTP server in this path and
no server PID is checked or required: the owner stops their own port-8085 server
MANUALLY before benchmarking (this script never stops anything), and only one
inference process runs at a time.

Safety rules:
  - ALL modes are read-only: no installs, no writes to Windows settings, registry,
    PATH, env vars, pagefile or affinity; the ONLY writes are log/CSV files under
    -LogDir (which must be OUTSIDE the repo tree);
  - never starts or stops a server, never stops or kills ANY process - if port
    8085 is still listening, -Preflight/-Run refuse and the OWNER stops it
    personally;
  - benchmark outputs are redirected with BENCH_OUT_ROOT=<LOG_DIR> (verified:
    bench-5070.bat OUTDIR line and bench-5070.sh line 73; default would be
    bench-results\bench-5070\... INSIDE the repo, which is never used here);
  - no GPU clock locking, no power limits, no overclock, no HAGS/power-plan changes;
  - no parallel GPU workloads are started here; Sample's loop calls nvidia-smi once
    per interval and every call exits by itself (no background process to stop);
  - Check and Sample are NEVER gated on GPU idleness - they stay usable while the
    GPU is busy. Only the benchmark path (-Preflight and -Run) applies the idle
    gate, which fails closed when telemetry or the idle reference is unavailable;
  - every native command's exit code is printed immediately after it runs;
  - nvidia-smi field names, the -q output format, WDDM compute-process visibility and
    the HwSchMode registry value are UNVERIFIED by agent: fields are resolved at
    runtime against --help-query-gpu / --help-query-compute-apps (only fields the
    installed driver lists are used), -q is parsed as XML with a text fallback, and
    anything missing is recorded UNAVAILABLE - NEVER read as "GPU is free" and
    NEVER used as proof of idleness (the WDDM process list is not an idle proof).

Modes (exactly one; none given = Check):
  pwsh -File scripts/windows-rtx5070-validation.ps1 -LogDir <LOG_DIR>
  pwsh -File scripts/windows-rtx5070-validation.ps1 -LogDir <LOG_DIR> -Sample -SampleSeconds 30
  pwsh -File scripts/windows-rtx5070-validation.ps1 -LogDir <LOG_DIR> -Preflight `
       -IdleReferenceFile <sample.csv> -IdleUtilTolerancePct <pct> -IdleVramToleranceMiB <n>
  pwsh -File scripts/windows-rtx5070-validation.ps1 -LogDir <LOG_DIR> -Run `
       -IdleReferenceFile <sample.csv> -IdleUtilTolerancePct <pct> -IdleVramToleranceMiB <n> [-PackPath <path>]

Output rules (never overwrite anything):
  - -OutFile must resolve INSIDE -LogDir; the script REFUSES (exit 2) any path
    outside it, any existing file, and creates CSV/summary/log files exclusively
    (CreateNew semantics) - existing logs are never overwritten.
  - -Sample validity rule (fixed policy, deliberately NOT a parameter to keep
    the interface small): a collected sample counts as valid only when BOTH
    utilization.gpu AND memory.used parse as numbers. The run is accepted only
    when valid-both samples >= 90% of the EXPECTED sample count
    (expected = ceil(-SampleSeconds / -IntervalSeconds)) AND valid-both >= 3;
    otherwise -Sample exits 4 (fail closed). A missing/empty ComputeApps column
    alone (normal under WDDM) never fails it.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LogDir,                       # <LOG_DIR> - must live OUTSIDE the repo tree
    [switch]$Check,                        # default mode: read-only inventory (R4); usable while GPU busy
    [switch]$Sample,                       # fixed-duration telemetry -> CSV + min/median/max; usable while GPU busy
    [int]$SampleSeconds = 30,
    [double]$IntervalSeconds = 1.0,
    [string]$OutFile,                      # optional CSV path; if given it MUST resolve INSIDE -LogDir
    [switch]$Preflight,                    # idle gate BEFORE benchmarking (no server involved)
    [string]$IdleReferenceFile,            # required for -Preflight and -Run: an earlier Sample CSV
    [double]$IdleUtilTolerancePct = -1,    # required (>=0): owner-configured, current util <= ref median + this
    [int]$IdleVramToleranceMiB = -1,       # required (>=0): owner-configured, current VRAM <= ref median + this
    [switch]$Run,                          # executes ONLY the BASELINE.md procedure (bench-5070.bat, standalone)
    [string]$CudaDir,                      # <CUDA_DIR> for nvcc (Check)
    [string]$PackPath                      # optional PACK= override for bench-5070.bat (-Run only)
)
$ErrorActionPreference = "Continue"

# ---- mode selection -------------------------------------------------------
$modeCount = [int]$Check.IsPresent + [int]$Sample.IsPresent + [int]$Preflight.IsPresent + [int]$Run.IsPresent
if ($modeCount -gt 1) {
    Write-Host "REFUSE: give exactly one of -Check, -Sample, -Preflight, -Run."
    exit 2
}
$Mode = if ($Sample) { "Sample" } elseif ($Preflight) { "Preflight" } elseif ($Run) { "Run" } else { "Check" }

$repo = Split-Path -Parent $PSScriptRoot
$repoFull = [IO.Path]::GetFullPath($repo)
try { $logFull = [IO.Path]::GetFullPath($LogDir) } catch {
    Write-Host "REFUSE: -LogDir is not a valid path: $LogDir"; exit 2
}
if ($logFull.StartsWith($repoFull, [StringComparison]::OrdinalIgnoreCase)) {
    Write-Host "REFUSE: -LogDir must be outside the repo tree ($repoFull); got $logFull"
    exit 2
}
New-Item -ItemType Directory -Force -Path $logFull | Out-Null
Write-Host "mode   : $Mode"
Write-Host "repo   : $repoFull"
Write-Host "logdir : $logFull"

# ---- benchmark idle gate (Preflight / Run only; fail closed) ---------------
function Test-PortListener {
    param([int]$Port)
    try {
        $conns = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction Stop)
        return @{ Known = $true; Conns = @() + $conns }
    } catch {
        # No listener comes back as "no objects found" (message may be localized). Anything
        # else makes the probe UNKNOWN, and every consumer then REFUSES - fail safe.
        if ($_.Exception.Message -match "No .*NetTCPConnection") { return @{ Known = $true; Conns = @() } }
        return @{ Known = $false; Conns = @(); Error = $_.Exception.Message }
    }
}

function Get-IdleReferenceMedians {
    # Parse the earlier Sample CSV -> medians, or $null on ANY problem (caller refuses).
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try { $rows = @(Import-Csv -LiteralPath $Path) } catch { return $null }
    if ($rows.Count -eq 0) { return $null }
    $props = @($rows[0].PSObject.Properties.Name)
    $utilCol = $props | Where-Object { $_ -like "*UtilPct*" } | Select-Object -First 1
    $vramCol = $props | Where-Object { $_ -like "*UsedVRAM*" } | Select-Object -First 1
    if (-not $utilCol -or -not $vramCol) { return $null }
    $utils = @(); $vrams = @()
    foreach ($r in $rows) {
        $d = 0.0
        if ([double]::TryParse($r.$utilCol, [ref]$d)) { $utils += $d }
        $d = 0.0
        if ([double]::TryParse($r.$vramCol, [ref]$d)) { $vrams += $d }
    }
    if ($utils.Count -eq 0 -or $vrams.Count -eq 0) { return $null }   # fail closed: no usable telemetry in the reference
    $us = $utils | Sort-Object; $vs = $vrams | Sort-Object
    return @{
        Util = $us[[int][math]::Floor(($us.Count - 1) / 2)]
        Vram = $vs[[int][math]::Floor(($vs.Count - 1) / 2)]
        Rows = $rows.Count
    }
}

function Assert-BenchmarkIdle {
    # The only idle gate in this script. Returns0 (pass) or a refusal exit code.
    # Idleness = current util/VRAM vs the recorded idle reference + owner tolerances.
    # The WDDM compute-process list is NEVER consulted as proof of idleness.
    # Fail closed on: unknown8085 probe,8085 still listening, missing/unparseable
    # idle reference, unavailable nvidia-smi telemetry, missing thresholds.
    if ($IdleUtilTolerancePct -lt 0 -or $IdleVramToleranceMiB -lt 0) {
        Write-Host "REFUSE: -IdleUtilTolerancePct and -IdleVramToleranceMiB are required (owner-configured, >= 0). Fail closed."
        return 2
    }
    $p8085 = Test-PortListener -Port 8085
    if (-not $p8085.Known) {
        Write-Host "REFUSE: could not probe port 8085 (Get-NetTCPConnection failed). Fail closed."
        return 3
    }
    if ($p8085.Conns.Count -gt 0) {
        Write-Host "REFUSE: port 8085 still has a listener. Stop that server YOURSELF in its own window - this script never stops processes. Two inference processes must never run together."
        return 3
    }
    $ref = Get-IdleReferenceMedians -Path $IdleReferenceFile
    if ($null -eq $ref) {
        Write-Host "REFUSE: idle reference unavailable or unparseable ($IdleReferenceFile). Fail closed - run -Sample first."
        return 4
    }
    Resolve-SmiFields
    $g = Get-GpuSample
    Write-Host ("[nvidia-smi --query-gpu] exit={0}" -f $g.Code)
    $utilRaw = if ($g.Values -and $g.Values.Contains("utilization.gpu")) { $g.Values["utilization.gpu"] } else { "UNAVAILABLE" }
    $vramRaw = if ($g.Values -and $g.Values.Contains("memory.used")) { $g.Values["memory.used"] } else { "UNAVAILABLE" }
    $util = 0.0; $vram = 0.0
    if ($utilRaw -eq "UNAVAILABLE" -or -not [double]::TryParse($utilRaw, [ref]$util)) {
        Write-Host "REFUSE: GPU utilization telemetry unavailable. Fail closed (a missing field is never read as idle)."
        return 4
    }
    if ($vramRaw -eq "UNAVAILABLE" -or -not [double]::TryParse($vramRaw, [ref]$vram)) {
        Write-Host "REFUSE: used-VRAM telemetry unavailable. Fail closed (a missing field is never read as idle)."
        return 4
    }
    $utilLimit = $ref.Util + $IdleUtilTolerancePct
    $vramLimit = $ref.Vram + $IdleVramToleranceMiB
    Write-Host ("[idle-gate] reference ({1} rows): util median={0}%, vram median={2} MiB" -f $ref.Util, $ref.Rows, $ref.Vram)
    Write-Host ("[idle-gate] limits: util <= {0}% (ref + {1}), vram <= {2} MiB (ref + {3})" -f $utilLimit, $IdleUtilTolerancePct, $vramLimit, $IdleVramToleranceMiB)
    Write-Host ("[idle-gate] current: util={0}%, vram={1} MiB" -f $util, $vram)
    if ($util -gt $utilLimit) {
        Write-Host "REFUSE: GPU utilization is above the idle reference + tolerance (something is using the GPU)."
        return 4
    }
    if ($vram -gt $vramLimit) {
        Write-Host "REFUSE: used VRAM is above the idle reference + tolerance (something holds memory)."
        return 4
    }
    Write-Host "[idle-gate] PASS - GPU is within the recorded idle envelope."
    return 0
}

# ---- nvidia-smi runtime resolution (all field names UNVERIFIED by agent) ---
$script:SmiAvailable = [bool](Get-Command nvidia-smi -ErrorAction SilentlyContinue)
$script:GpuFieldHelp = $null
$script:AppFields = $null

function Resolve-SmiFields {
    if (-not $script:SmiAvailable) { return }
    $help = & nvidia-smi --help-query-gpu 2>&1 | Out-String
    $code = $LASTEXITCODE                       # read immediately
    Write-Host ("[nvidia-smi --help-query-gpu] exit={0}" -f $code)
    if ($code -ne 0) { return }
    $script:GpuFieldHelp = $help
    $ahelp = & nvidia-smi --help-query-compute-apps 2>&1 | Out-String
    $acode = $LASTEXITCODE                      # read immediately
    Write-Host ("[nvidia-smi --help-query-compute-apps] exit={0}" -f $acode)
    if ($acode -eq 0) { $script:AppFieldHelp = $ahelp } else { $script:AppFieldHelp = $null }
}
$script:AppFieldHelp = $null

# Ordered candidates; clocks_throttle_reasons.active is forced LAST because its csv
# value may contain commas (parsed as the remainder of the line).
$script:GpuCandidates = @(
    "utilization.gpu", "memory.used", "clocks.gr", "clocks.mem", "temperature.gpu", "power.draw",
    "pcie.link.gen.current", "pcie.link.gen.max", "pcie.link.width.current", "pcie.link.width.max",
    "clocks_throttle_reasons.active"
)
$script:AppCandidates = @("pid", "process_name", "used_memory")

function Get-ResolvedGpuFields {
    if (-not $script:GpuFieldHelp) { return $null }
    $ok = @()
    foreach ($c in $script:GpuCandidates) {
        if ($script:GpuFieldHelp -match ("\b" + [regex]::Escape($c) + "\b")) { $ok += $c }
    }
    # keep the throttle field last even if the help reordered our scan
    $thr = @($ok | Where-Object { $_ -eq "clocks_throttle_reasons.active" })
    $rest = @($ok | Where-Object { $_ -ne "clocks_throttle_reasons.active" })
    return @($rest + $thr)
}
function Get-ResolvedAppFields {
    if (-not $script:AppFieldHelp) { return $null }
    $ok = @()
    foreach ($c in $script:AppCandidates) {
        if ($script:AppFieldHelp -match ("\b" + [regex]::Escape($c) + "\b")) { $ok += $c }
    }
    if ($ok.Count -eq 0) { return $null }
    return $ok
}

function Get-GpuSample {
    # One nvidia-smi call; returns @{ Code; Values = ordered hashtable or $null }.
    $fields = Get-ResolvedGpuFields
    if (-not $fields) { return @{ Code = $null; Values = $null; Reason = "no resolved fields" } }
    $sel = $fields -join ","
    $out = & nvidia-smi --query-gpu=$sel --format=csv,noheader,nounits 2>&1 | Out-String
    $code = $LASTEXITCODE                       # read immediately
    if ($code -ne 0) { return @{ Code = $code; Values = $null; Reason = "query failed" } }
    $line = ($out -split "`r?`n" | Where-Object { $_ -ne "" } | Select-Object -First 1)
    if (-not $line) { return @{ Code = $code; Values = $null; Reason = "empty output" } }
    # throttle reasons may contain commas: it is last, so split with a limit and rejoin
    $parts = $line -split ",", ($fields.Count)
    $vals = [ordered]@{}
    for ($i = 0; $i -lt $fields.Count; $i++) {
        $v = if ($i -lt $parts.Count) { $parts[$i].Trim() } else { "" }
        if ($v -eq "" -or $v -match "^\[?N/A") { $v = "UNAVAILABLE" }
        $vals[$fields[$i]] = $v
    }
    return @{ Code = $code; Values = $vals; Reason = "" }
}

function Get-ComputeApps {
    $fields = Get-ResolvedAppFields
    if (-not $fields) { return @{ Code = $null; Text = "UNAVAILABLE"; Reason = "no resolved fields" } }
    $out = & nvidia-smi --query-compute-apps=($fields -join ",") --format=csv,noheader 2>&1 | Out-String
    $code = $LASTEXITCODE                       # read immediately
    if ($code -ne 0) { return @{ Code = $code; Text = "UNAVAILABLE"; Reason = "query failed" } }
    $rows = @($out -split "`r?`n" | Where-Object { $_ -ne "" })
    if ($rows.Count -eq 0) {
        # An empty list on WDDM proves nothing - never read it as "free".
        return @{ Code = $code; Text = "none-reported (WDDM may hide processes; NOT proof of an idle GPU)"; Reason = "" }
    }
    return @{ Code = $code; Text = ($rows -join " | "); Reason = "" }
}

function Get-QSection {
    # BAR1 + driver model from nvidia-smi -q: XML first, text fallback, else UNAVAILABLE.
    $res = @{ Bar1 = "UNAVAILABLE"; DriverModel = "UNAVAILABLE"; Code = $null }
    if (-not $script:SmiAvailable) { return $res }
    $xmlOut = & nvidia-smi -q -x 2>&1 | Out-String
    $code = $LASTEXITCODE                       # read immediately
    $res.Code = $code
    if ($code -eq 0) {
        try {
            [xml]$doc = $xmlOut
            $bar = $doc.SelectSingleNode("//*[contains(translate(name(),'ABCDEFGHIJKLMNOPQRSTUVWXYZ','abcdefghijklmnopqrstuvwxyz'),'bar1')]")
            if ($bar) {
                $tot = $bar.SelectSingleNode(".//*[contains(translate(name(),'ABCDEFGHIJKLMNOPQRSTUVWXYZ','abcdefghijklmnopqrstuvwxyz'),'total')]")
                if ($tot -and $tot.InnerText -match "(\d+)") { $res.Bar1 = "$($Matches[1]) MiB (XML; indicator only, not proof of Resizable BAR)" }
            }
            $dm = $doc.SelectSingleNode("//*[contains(translate(name(),'ABCDEFGHIJKLMNOPQRSTUVWXYZ','abcdefghijklmnopqrstuvwxyz'),'driver_model')]")
            if ($dm) {
                $cur = $dm.SelectSingleNode(".//*[contains(translate(name(),'ABCDEFGHIJKLMNOPQRSTUVWXYZ','abcdefghijklmnopqrstuvwxyz'),'current')]")
                if ($cur -and $cur.InnerText) { $res.DriverModel = "$($cur.InnerText.Trim()) (XML)" }
            }
        } catch { $res.Reason = "xml parse failed" }
    }
    if ($res.Bar1 -eq "UNAVAILABLE" -or $res.DriverModel -eq "UNAVAILABLE") {
        $txt = & nvidia-smi -q 2>&1 | Out-String
        $tcode = $LASTEXITCODE                   # read immediately
        $res.Code = $tcode
        if ($tcode -eq 0) {
            if ($res.Bar1 -eq "UNAVAILABLE" -and $txt -match "(?s)BAR1\s*\r?\n\s*Total\s*:\s*(\d+)\s*MiB") {
                $res.Bar1 = "$($Matches[1]) MiB (text; indicator only, not proof of Resizable BAR)"
            }
            if ($res.DriverModel -eq "UNAVAILABLE" -and $txt -match "(?s)Driver Model\s*\r?\n\s*Current\s*:\s*(\S+)") {
                $res.DriverModel = "$($Matches[1]) (text)"
            }
        }
    }
    return $res
}

# ---- shared read-only inventory pieces ------------------------------------
function Invoke-Native {
    param([string]$Label, [string]$FilePath, [string[]]$ArgumentList = @())
    if (-not (Get-Command $FilePath -ErrorAction SilentlyContinue)) {
        Write-Host ("[{0}] exit=NOT RUN (command not found: {1})" -f $Label, $FilePath)
        return @{ Code = $null; Output = "" }
    }
    $out = & $FilePath @ArgumentList 2>&1 | Out-String
    $code = $LASTEXITCODE                       # read immediately
    Write-Host ("[{0}] exit={1}" -f $Label, $code)
    ($out -split "`r?`n") | Where-Object { $_ -ne "" } | Select-Object -First 6 |
        ForEach-Object { Write-Host ("    " + $_) }
    return @{ Code = $code; Output = $out }
}

function Write-Inventory {
    Write-Host ""
    Write-Host "== GPU / driver (nvidia-smi; field names resolved at runtime, UNVERIFIED by agent) =="
    if ($script:SmiAvailable) {
        $g = Get-GpuSample
        Write-Host ("[nvidia-smi --query-gpu] exit={0}" -f $g.Code)
        if ($g.Values) {
            foreach ($k in $g.Values.Keys) { Write-Host ("    {0} = {1}" -f $k, $g.Values[$k]) }
        } else {
            Write-Host ("    UNAVAILABLE ({0})" -f $g.Reason)
        }
        $name = & nvidia-smi --query-gpu=name,driver_version --format=csv,noheader 2>&1 | Out-String
        $ncode = $LASTEXITCODE                   # read immediately
        Write-Host ("[nvidia-smi name,driver_version] exit={0} -> {1}" -f $ncode, ($name.Trim() -replace "`r?`n", " / "))
        $q = Get-QSection
        Write-Host ("[nvidia-smi -q] exit={0}" -f $q.Code)
        Write-Host ("    BAR1 = {0}" -f $q.Bar1)
        Write-Host ("    Driver model = {0}" -f $q.DriverModel)
    } else {
        Write-Host "[nvidia-smi] exit=NOT RUN (command not found) -> GPU fields UNAVAILABLE"
    }

    Write-Host ""
    Write-Host "== nvcc (from <CUDA_DIR> if given, else PATH) =="
    $nvccPath = "nvcc"; $src = "PATH"
    if ($CudaDir) {
        $cand = Join-Path $CudaDir "bin\nvcc.exe"
        if (Test-Path $cand) { $nvccPath = $cand; $src = "-CudaDir" }
    }
    Invoke-Native "nvcc --version (source: $src)" $nvccPath @("--version") | Out-Null

    Write-Host ""
    Write-Host "== Build tools =="
    $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
        Invoke-Native "vswhere" $vswhere @("-latest", "-products", "*", "-property", "displayName") | Out-Null
    } else {
        Write-Host "[vswhere] exit=NOT RUN (not found: $vswhere)"
    }
    Invoke-Native "cmake --version" "cmake" @("--version") | Out-Null
    Invoke-Native "ninja --version" "ninja" @("--version") | Out-Null

    Write-Host ""
    Write-Host "== PowerShell =="
    Write-Host ("[powershell] {0}" -f $PSVersionTable.PSVersion.ToString())

    Write-Host ""
    Write-Host "== CPU / RAM / pagefile / Windows (read-only CIM) =="
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    Write-Host ("[cpu] model={0} cores={1} logical={2}" -f $cpu.Name.Trim(), $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors)
    Write-Host "[cpu] P/E topology = UNAVAILABLE via built-in read-only CLI (no extra tools installed; Task Manager shows it)"
    $cs = Get-CimInstance Win32_ComputerSystem
    Write-Host ("[ram] total={0} GiB" -f [math]::Round($cs.TotalPhysicalMemory / 1GB, 1))
    Get-CimInstance Win32_PageFileUsage | ForEach-Object {
        Write-Host ("[pagefile] {0} allocated={1} MiB current={2} MiB (read only)" -f $_.Name, $_.AllocatedBaseSize, $_.CurrentUsage)
    }
    $os = Get-CimInstance Win32_OperatingSystem
    Write-Host ("[windows] {0} version={1} build={2}" -f $os.Caption, $os.Version, $os.BuildNumber)

    Write-Host ""
    Write-Host "== Platform state (read only; NOTHING here may be changed) =="
    Write-Host "[note] PCIe link drops at idle for power saving: the Check reading is an IDLE reading;"
    Write-Host "       an idle reading proves nothing - re-read under load with -Sample during a run (R4)."
    $hags = "UNAVAILABLE"
    try {
        $val = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -Name HwSchMode -ErrorAction Stop).HwSchMode
        $hags = "$val (HwSchMode raw value; meaning UNVERIFIED by agent)"
    } catch { $hags = "UNAVAILABLE (value HwSchMode not present)" }
    Write-Host ("[HAGS] {0}" -f $hags)
    $plan = Invoke-Native "powercfg /getactivescheme" "powercfg" @("/getactivescheme")
    Write-Host "[resizable BAR] only the BAR1 indicator above - the authoritative source is BIOS/driver tooling (out of scope)"
}

# ===========================================================================
if ($Mode -eq "Check") {
    Write-Inventory
    Write-Host ""
    Write-Host "Check done (read-only; never blocked by GPU load)."
    exit 0
}

if ($Mode -eq "Sample") {
    if ($SampleSeconds -lt 1) { Write-Host "REFUSE: -SampleSeconds must be >= 1."; exit 2 }
    if ($IntervalSeconds -le 0) { Write-Host "REFUSE: -IntervalSeconds must be > 0."; exit 2 }
    Resolve-SmiFields
    $csv = if ($OutFile) { [IO.Path]::GetFullPath($OutFile) } else {
        Join-Path $logFull ("sample-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".csv") }
    if ($csv.StartsWith($repoFull, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "REFUSE: -OutFile must be outside the repo tree ($repoFull); got $csv"; exit 2
    }
    if ($OutFile -and -not $csv.StartsWith($logFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "REFUSE: -OutFile must resolve INSIDE -LogDir ($logFull); got $csv"; exit 2
    }
    if (Test-Path -LiteralPath $csv) {
        Write-Host "REFUSE: output file already exists - existing logs are never overwritten: $csv"; exit 2
    }
    if (Test-Path -LiteralPath ($csv + ".summary.txt")) {
        Write-Host "REFUSE: summary file already exists - existing logs are never overwritten: $csv.summary.txt"; exit 2
    }
    $csvDir = Split-Path -Parent $csv
    if ($csvDir -and -not (Test-Path $csvDir)) { New-Item -ItemType Directory -Force -Path $csvDir | Out-Null }
    $cols = "Timestamp,UtilPct,UsedVRAM_MiB,SMClock_MHz,MemClock_MHz,Temp_C,Power_W,PCIeGenCur,PCIeGenMax,PCIeWidthCur,PCIeWidthMax,ThrottleReasons,ComputeApps"
    # CreateNew = create exclusively; refuses if the file appeared in between (race-safe).
    try {
        $fs = [IO.File]::Open($csv, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $sw = New-Object IO.StreamWriter($fs)
        $sw.WriteLine($cols)
        $sw.Dispose(); $fs.Dispose()
    } catch {
        Write-Host "REFUSE: cannot create output exclusively (file exists?): $csv"; exit 2
    }
    $rows = @()
    $deadline = (Get-Date).AddSeconds($SampleSeconds)
    $n = 0; $lastGpuCode = $null; $lastAppCode = $null; $fail = 0
    Write-Host "sampling for $SampleSeconds s every $IntervalSeconds s -> $csv"
    while ((Get-Date) -lt $deadline) {
        $t0 = Get-Date
        $g = Get-GpuSample
        $a = Get-ComputeApps
        $lastGpuCode = $g.Code; $lastAppCode = $a.Code
        if ($g.Code -ne 0 -and $g.Code -ne $null) { $fail++ }
        if ($a.Code -ne 0 -and $a.Code -ne $null) { $fail++ }
        $v = $g.Values
        $get = { param($k) if ($v -and $v.Contains($k)) { $v[$k] } else { "UNAVAILABLE" } }
        $row = @(
            (Get-Date -Format "yyyy-MM-dd HH:mm:ss"),
            (& $get "utilization.gpu"), (& $get "memory.used"), (& $get "clocks.gr"), (& $get "clocks.mem"),
            (& $get "temperature.gpu"), (& $get "power.draw"),
            (& $get "pcie.link.gen.current"), (& $get "pcie.link.gen.max"),
            (& $get "pcie.link.width.current"), (& $get "pcie.link.width.max"),
            (& $get "clocks_throttle_reasons.active"),
            $a.Text
        )
        $rows += ,@($row)
        Add-Content -Path $csv -Value (($row | ForEach-Object { '"' + ($_ -replace '"', '""') + '"' }) -join ",") -Encoding utf8
        $n++
        Write-Host ("[sample {0}] smi-gpu exit={1} smi-apps exit={2}" -f $n, $g.Code, $a.Code)
        $elapsed = ((Get-Date) - $t0).TotalMilliseconds
        $sleep = [int]($IntervalSeconds * 1000 - $elapsed)
        if ($sleep -gt 0) { Start-Sleep -Milliseconds $sleep }
    }
    Write-Host ("[last nvidia-smi --query-gpu] exit={0}; [last --query-compute-apps] exit={1}; nonzero-exit intervals={2}" -f `
        $lastGpuCode, $lastAppCode, $fail)
    if ($n -eq 0) { Write-Host "SAMPLE RESULT: no samples collected"; exit 1 }

    # min/median/max over the numeric columns (UNAVAILABLE rows skipped per column)
    $numericIdx = 1..11
    $names = ($cols -split ",")
    $summary = @("samples=$n interval=${IntervalSeconds}s csv=$csv", "column,min,median,max")
    foreach ($i in $numericIdx) {
        $nums = @()
        foreach ($r in $rows) {
            $d = 0.0
            if ([double]::TryParse($r[$i], [ref]$d)) { $nums += $d }
        }
        if ($nums.Count -eq 0) { $summary += ("{0},UNAVAILABLE,UNAVAILABLE,UNAVAILABLE" -f $names[$i]); continue }
        $s = $nums | Sort-Object
        $med = $s[[int][math]::Floor(($s.Count - 1) / 2)]
        $summary += ("{0},{1},{2},{3}" -f $names[$i], ($s | Select-Object -First 1), $med, ($s | Select-Object -Last 1))
    }
    $summary += ("ThrottleReasons distinct: " + ((@($rows | ForEach-Object { $_[11] } | Sort-Object -Unique)) -join " ; "))
    $summary += ("ComputeApps distinct: " + ((@($rows | ForEach-Object { $_[12] } | Sort-Object -Unique)) -join " ; "))
    $summaryPath = $csv + ".summary.txt"
    try {
        $fs2 = [IO.File]::Open($summaryPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $sw2 = New-Object IO.StreamWriter($fs2)
        foreach ($line in $summary) { $sw2.WriteLine($line) }
        $sw2.Dispose(); $fs2.Dispose()
    } catch {
        Write-Host "REFUSE: summary file already exists - existing logs are never overwritten: $summaryPath"; exit 2
    }
    $summary | ForEach-Object { Write-Host $_ }
    Write-Host "summary written: $summaryPath"
    Write-Host "NOTE: an empty/UNAVAILABLE ComputeApps column is NEVER read as an idle GPU."

    # Sample validity (fixed policy): a sample is valid only when BOTH
    # utilization.gpu and memory.used parse as numbers. Accept only when
    # valid-both >= 90% of the EXPECTED samples AND valid-both >= 3; else exit 4.
    # Missing ComputeApps alone (normal under WDDM - informational) never fails.
    $expected = [int][math]::Ceiling($SampleSeconds / $IntervalSeconds)
    $validBoth = 0; $utilCount = 0; $vramCount = 0
    foreach ($r in $rows) {
        $du = 0.0; $dv = 0.0
        $uOk = [double]::TryParse($r[1], [ref]$du)
        $vOk = [double]::TryParse($r[2], [ref]$dv)
        if ($uOk) { $utilCount++ }
        if ($vOk) { $vramCount++ }
        if ($uOk -and $vOk) { $validBoth++ }
    }
    $minRequired = [math]::Max(3, [int][math]::Ceiling(0.9 * $expected))
    if ($validBoth -lt $minRequired) {
        Write-Host ("SAMPLE RESULT: FAIL - validity threshold not met: valid-both samples={0}; collected={1}; expected={2}; required>= {3} (90% of expected, minimum 3) -> exit 4." -f $validBoth, $n, $expected, $minRequired)
        Write-Host ("  per-field numeric: utilization.gpu={0}, memory.used={1}." -f $utilCount, $vramCount)
        Write-Host "ComputeApps alone being empty/UNAVAILABLE does NOT fail this check (WDDM)."
        exit 4
    }
    Write-Host ("SAMPLE RESULT: OK (valid-both={0} of collected={1}, expected={2}, required>={3}; util numeric={4}, vram numeric={5})." -f $validBoth, $n, $expected, $minRequired, $utilCount, $vramCount)
    exit 0
}

if ($Mode -eq "Preflight") {
    # No server, no PID, no test port: the benchmark path is standalone basalt-bench.
    if (-not $IdleReferenceFile) { Write-Host "REFUSE: -Preflight requires -IdleReferenceFile (an earlier -Sample CSV)."; exit 2 }
    Write-Host "[idle-reference] $IdleReferenceFile"
    $code = Assert-BenchmarkIdle
    if ($code -ne 0) { exit $code }
    Write-Host ""
    Write-Host "Preflight PASSED. The owner may now run -Run (standalone basalt-bench via bench-5070.bat)."
    Write-Host "Reminder: the owner's own port-8085 server must already be stopped manually before benchmarking."
    exit 0
}

if ($Mode -eq "Run") {
    # Execution model: STANDALONE basalt-bench.exe through scripts/bench-5070.bat
    # (the B1-B7 matrix in BASELINE.md section 2). No HTTP server, no -ServerPid,
    # no listener ownership checks - the owner stops their 8085 server manually
    # and the idle gate below guarantees no other GPU work is in flight.
    if (-not $IdleReferenceFile) { Write-Host "REFUSE: -Run requires -IdleReferenceFile (an earlier -Sample CSV)."; exit 2 }
    $code = Assert-BenchmarkIdle
    if ($code -ne 0) { exit $code }

    # The benchmark procedure is ONLY the one docs/fork-5070/BASELINE.md names:
    # "Commands are in scripts/bench-5070.bat" - no procedure is invented here.
    $bench = Join-Path $repo "scripts\bench-5070.bat"
    if (-not (Test-Path $bench)) {
        Write-Host "NO PROCEDURE: scripts/bench-5070.bat (the tool docs/fork-5070/BASELINE.md points at) is missing."
        Write-Host "This -Run mode implements no other procedure; the runbook falls back to its manual steps."
        exit 5
    }
    $benchLog = Join-Path $logFull ("bench-run-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
    if (Test-Path -LiteralPath $benchLog) {
        Write-Host "REFUSE: bench log already exists - existing logs are never overwritten: $benchLog"; exit 2
    }
    Write-Host "executing the BASELINE.md procedure: scripts\bench-5070.bat (log: $benchLog)"
    # Everything the bench writes lands under <LOG_DIR>: bench-5070.bat builds
    # OUTDIR as "%BENCH_OUT_ROOT%\\%STAMP%" (bench-5070.bat, unique-result-directory
    # block; bench-5070.sh line 73 is the same mechanism) and without this the
    # default is "bench-results\\bench-5070\\%STAMP%" INSIDE the repository,
    # which is never allowed here.
    $hadBenchOut = Test-Path Env:\BENCH_OUT_ROOT
    $oldBenchOut = $env:BENCH_OUT_ROOT
    $hadPack = Test-Path Env:\PACK
    $oldPack = $env:PACK
    try {
        $env:BENCH_OUT_ROOT = $logFull
        if ($PackPath) { $env:PACK = $PackPath }   # PACK= is documented by bench-5070.bat itself
        & $bench 2>&1 | Tee-Object -FilePath $benchLog
        $code = $LASTEXITCODE                      # read immediately, in the same command
    } finally {
        if ($hadBenchOut) { $env:BENCH_OUT_ROOT = $oldBenchOut } else { [Environment]::SetEnvironmentVariable("BENCH_OUT_ROOT", $null, "Process") }
        if ($PackPath) {
            if ($hadPack) { $env:PACK = $oldPack } else { [Environment]::SetEnvironmentVariable("PACK", $null, "Process") }
        }
    }
    Write-Host ("[bench-5070.bat] exit={0} (outputs under {1})" -f $code, (Join-Path $logFull "<stamp>"))
    exit $code
}
