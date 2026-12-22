<#
windows-rtx5070-validation.ps1 - read-only inventory (Check), fixed-duration telemetry
(Sample), benchmark guards (Benchmark -Preflight / -Run) for the RTX 5070 host.
PowerShell 7.

Safety rules (mission Part A):
  - ALL modes are read-only: no installs, no writes to Windows settings, registry,
    PATH, env vars, pagefile or affinity; the ONLY writes are log/CSV files under
    -LogDir (which must be OUTSIDE the repo tree);
  - never starts or stops a server, never stops or kills ANY process - including the
    owner's server on port 8085 (if it is still listening, -Preflight refuses and the
    OWNER stops it personally);
  - test servers use -TestPort, never 8085; -Preflight/-Run refuse 8085 outright;
  - no GPU clock locking, no power limits, no overclock, no HAGS/power-plan changes;
  - no parallel GPU workloads are started here; Sample's loop calls nvidia-smi once
    per interval and every call exits by itself (no background process to stop);
  - every native command's exit code is printed immediately after it runs;
  - nvidia-smi field names, the -q output format, WDDM compute-process visibility and
    the HwSchMode registry value are UNVERIFIED by agent: fields are resolved at
    runtime against --help-query-gpu / --help-query-compute-apps (only fields the
    installed driver lists are used), -q is parsed as XML with a text fallback, and
    anything missing is recorded UNAVAILABLE - NEVER read as "GPU is free".

Modes (exactly one; none given = Check):
  pwsh -File scripts/windows-rtx5070-validation.ps1 -LogDir <LOG_DIR>
  pwsh -File scripts/windows-rtx5070-validation.ps1 -LogDir <LOG_DIR> -Sample -SampleSeconds 30
  pwsh -File scripts/windows-rtx5070-validation.ps1 -LogDir <LOG_DIR> -Preflight `
       -IdleReferenceFile <path> -VramThresholdMiB <n> -TestPort <TEST_PORT>
  pwsh -File scripts/windows-rtx5070-validation.ps1 -LogDir <LOG_DIR> -Run `
       -ServerPid <pid> -TestPort <TEST_PORT> [-PackPath <path>]
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LogDir,                       # <LOG_DIR> - must live OUTSIDE the repo tree
    [switch]$Check,                        # default mode: read-only inventory (R4)
    [switch]$Sample,                       # fixed-duration telemetry -> CSV + min/median/max
    [int]$SampleSeconds = 30,
    [double]$IntervalSeconds = 1.0,
    [string]$OutFile,                      # optional CSV path (defaults into -LogDir)
    [switch]$Preflight,                    # BEFORE the owner starts the test server
    [string]$IdleReferenceFile,            # required with -Preflight: an earlier Sample CSV
    [int]$VramThresholdMiB,                # required with -Preflight: chosen BY THE OWNER from that reference
    [switch]$Run,                          # AFTER the owner started the test server
    [int]$ServerPid,                       # required with -Run: the owner's server PID
    [int]$TestPort,                        # required with -Preflight/-Run; never 8085
    [string]$CudaDir,                      # <CUDA_DIR> for nvcc (Check)
    [string]$PackPath                      # optional PACK= override for bench-5070.bat (-Run only)
)
$ErrorActionPreference = "Continue"

# ---- mode selection -------------------------------------------------------
$modeCount = [int]$Check + [int]$Sample + [int]$Preflight + [int]$Run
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

# ---- port guards (Preflight / Run only) -----------------------------------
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
if ($Mode -in @("Preflight", "Run")) {
    if ($TestPort -lt 1 -or $TestPort -gt 65535) {
        Write-Host "REFUSE: -TestPort is required and must be 1..65535 for -${Mode}."; exit 2
    }
    if ($TestPort -eq 8085) {
        Write-Host "REFUSE: -TestPort must never be 8085 (the owner's server port)."; exit 2
    }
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
    $csvDir = Split-Path -Parent $csv
    if ($csvDir -and -not (Test-Path $csvDir)) { New-Item -ItemType Directory -Force -Path $csvDir | Out-Null }
    $cols = "Timestamp,UtilPct,UsedVRAM_MiB,SMClock_MHz,MemClock_MHz,Temp_C,Power_W,PCIeGenCur,PCIeGenMax,PCIeWidthCur,PCIeWidthMax,ThrottleReasons,ComputeApps"
    Set-Content -Path $csv -Value $cols -Encoding utf8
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
    Set-Content -Path $summaryPath -Value $summary -Encoding utf8
    $summary | ForEach-Object { Write-Host $_ }
    Write-Host "summary written: $summaryPath"
    Write-Host "NOTE: an empty/UNAVAILABLE ComputeApps column is NEVER read as an idle GPU."
    exit 0
}

if ($Mode -eq "Preflight") {
    if (-not $IdleReferenceFile) { Write-Host "REFUSE: -Preflight requires -IdleReferenceFile (an earlier -Sample CSV, supplied by the owner)."; exit 2 }
    if (-not $VramThresholdMiB -or $VramThresholdMiB -le 0) { Write-Host "REFUSE: -Preflight requires -VramThresholdMiB (> 0), chosen by the owner from the idle reference."; exit 2 }
    if (-not (Test-Path $IdleReferenceFile)) { Write-Host "REFUSE: -IdleReferenceFile not found: $IdleReferenceFile"; exit 2 }
    Write-Host "[idle-reference] $IdleReferenceFile"
    try {
        $idle = Import-Csv -LiteralPath $IdleReferenceFile
        $col = $idle[0].PSObject.Properties.Name | Where-Object { $_ -like "*UsedVRAM*" } | Select-Object -First 1
        if ($col) {
            $nums = @($idle | ForEach-Object { $d = 0.0; if ([double]::TryParse($_.$col, [ref]$d)) { $d } })
            if ($nums.Count -gt 0) {
                $s = $nums | Sort-Object
                Write-Host ("[idle-reference] UsedVRAM median from sample: {0} MiB over {1} rows" -f $s[[int][math]::Floor(($s.Count - 1) / 2)], $s.Count)
            }
        } else {
            Write-Host "[idle-reference] no UsedVRAM column parsed - owner to confirm this is a Sample CSV (recorded, not refused)"
        }
    } catch {
        Write-Host "[idle-reference] unreadable as CSV - recorded, not refused (owner-supplied file)"
    }

    $p8085 = Test-PortListener -Port 8085
    if (-not $p8085.Known) { Write-Host "REFUSE: could not probe port 8085 (Get-NetTCPConnection failed) - resolve before preflight."; exit 3 }
    if ($p8085.Conns.Count -gt 0) {
        Write-Host "REFUSE: port 8085 still has a listener. Stop that server YOURSELF in its own window - this script never stops processes."
        exit 3
    }
    $p = Test-PortListener -Port $TestPort
    if (-not $p.Known) { Write-Host "REFUSE: could not probe -TestPort $TestPort (Get-NetTCPConnection failed)."; exit 3 }
    if ($p.Conns.Count -gt 0) {
        Write-Host "REFUSE: -TestPort $TestPort already has a listener. Preflight runs BEFORE the test server starts."
        exit 3
    }
    Write-Host "[ports] 8085: no listener; ${TestPort}: no listener - OK for preflight"

    Resolve-SmiFields
    $g = Get-GpuSample
    Write-Host ("[nvidia-smi --query-gpu] exit={0}" -f $g.Code)
    $used = if ($g.Values -and $g.Values.Contains("memory.used")) { $g.Values["memory.used"] } else { "UNAVAILABLE" }
    $usedNum = 0.0
    if ($used -ne "UNAVAILABLE" -and [double]::TryParse($used, [ref]$usedNum)) {
        Write-Host ("[vram] used={0} MiB threshold={1} MiB (owner-supplied)" -f $usedNum, $VramThresholdMiB)
        if ($usedNum -gt $VramThresholdMiB) {
            Write-Host "REFUSE: used VRAM is above the owner's threshold - resolve what holds it (do NOT kill anything; ask the owner)."
            exit 4
        }
        Write-Host "[vram] within threshold - OK"
    } else {
        Write-Host "REFUSE: used VRAM is UNAVAILABLE - a missing field is never read as a free GPU."
        exit 4
    }
    Write-Host ""
    Write-Host "Preflight PASSED. The owner may now start the test server on port $TestPort in a separate window."
    exit 0
}

if ($Mode -eq "Run") {
    if (-not $ServerPid -or $ServerPid -le 0) { Write-Host "REFUSE: -Run requires -ServerPid (the owner's test-server process)."; exit 2 }
    $p = Test-PortListener -Port $TestPort
    if (-not $p.Known) { Write-Host "REFUSE: could not probe -TestPort $TestPort (Get-NetTCPConnection failed)."; exit 3 }
    $mine = @($p.Conns | Where-Object { $_.OwningProcess -eq $ServerPid })
    if ($mine.Count -eq 0) {
        if ($p.Conns.Count -gt 0) {
            $owner = ($p.Conns | ForEach-Object { $_.OwningProcess } | Sort-Object -Unique) -join ","
            Write-Host "REFUSE: a listener on $TestPort exists but belongs to PID(s) $owner, not -ServerPid $ServerPid."
        } else {
            Write-Host "REFUSE: no listener on -TestPort $TestPort - the server is not up (start it in its own window first)."
        }
        exit 3
    }
    try {
        $proc = Get-Process -Id $ServerPid -ErrorAction Stop
        Write-Host ("[server] PID {0} name={1} start={2} (recorded)" -f $ServerPid, $proc.ProcessName, $proc.StartTime)
    } catch {
        Write-Host "REFUSE: cannot read the process for -ServerPid (get-process failed)."; exit 3
    }

    # The benchmark procedure is ONLY the one docs/fork-5070/BASELINE.md names:
    # "Commands are in scripts/bench-5070.bat" - no procedure is invented here.
    $bench = Join-Path $repo "scripts\bench-5070.bat"
    if (-not (Test-Path $bench)) {
        Write-Host "NO PROCEDURE: scripts/bench-5070.bat (the tool docs/fork-5070/BASELINE.md points at) is missing."
        Write-Host "This -Run mode implements no other procedure; the runbook falls back to its manual steps."
        exit 5
    }
    $benchLog = Join-Path $logFull ("bench-run-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
    Write-Host "executing the BASELINE.md procedure: scripts\bench-5070.bat (log: $benchLog)"
    $hadPack = Test-Path Env:\PACK
    $oldPack = $env:PACK
    try {
        if ($PackPath) { $env:PACK = $PackPath }   # PACK= is documented by bench-5070.bat itself
        & $bench 2>&1 | Tee-Object -FilePath $benchLog
        $code = $LASTEXITCODE                      # read immediately, in the same command
    } finally {
        if ($PackPath) {
            if ($hadPack) { $env:PACK = $oldPack } else { [Environment]::SetEnvironmentVariable("PACK", $null, "Process") }
        }
    }
    Write-Host ("[bench-5070.bat] exit={0}" -f $code)
    exit $code
}
