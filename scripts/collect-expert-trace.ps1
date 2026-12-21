# scripts\collect-expert-trace.ps1 - Stage 3: expert-usage trace collection on coding/debugging/system workloads.
# Uses ONLY existing flags (CONFIRMED in source): --expert-profile-save, --expert-profile-save-every,
# --dump-routing, --stats. Does not modify weights, router, CUDA, or preset. Sequential: one server, one
# request at a time (--max-running 1). Outputs go to bench-results\expert-trace\ for offline analysis with
# tools\analyze_expert_profile.py.
#
# NOTE on flags: only flags confirmed in source are used here. The serve port flag name must be confirmed
# with `bin\basalt.exe serve --help` first (engineering rule: never invent flags) - pass it via -ServeArgs.
param(
    [Parameter(Mandatory=$true)][string]$Model,
    [string]$Basalt = "bin\basalt.exe",
    [string]$OutRoot = "bench-results\expert-trace",
    [string]$ServeArgs = "",
    [int]$HttpTimeoutSec = 300,
    [int]$ReadyTimeoutSec = 180
)
$ErrorActionPreference = "Continue"
if (-not (Test-Path -LiteralPath $Model)) {
    Write-Host "STATUS: BLOCKED - model not found: $Model (USER VERIFICATION PENDING)"
    exit 2
}
if (-not (Test-Path -LiteralPath $Basalt)) {
    Write-Host "STATUS: BLOCKED - engine not found: $Basalt"
    exit 2
}
New-Item -ItemType Directory -Force -Path $OutRoot | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$runDir = Join-Path $OutRoot $stamp
New-Item -ItemType Directory -Force -Path $runDir | Out-Null
$prof = Join-Path $runDir "swift-expert.prof"
$routing = Join-Path $runDir "routing.bin"
$log = Join-Path $runDir "serve.log"

# Three fixed workloads (identical every run): coding, debugging, system planning. Short and deterministic.
$workloads = @(
    @{ name = "coding";   prompt = "Write a Python function parse_csv_records(path) that reads a CSV with a header row and returns a list of dicts, skipping blank lines. Reply with code only." },
    @{ name = "debugging"; prompt = "A C++ program crashes with SIGSEGV when std::vector::push_back reallocates while a pointer into the old buffer is held. Explain the bug in two sentences and give the fix." },
    @{ name = "system";   prompt = "List the shell commands to: create a backup of /etc/nginx, diff it against the current config, and roll back if the diff is non-empty. Commands only, one per line." }
)

$serveFlags = @("--expert-profile-save", $prof, "--expert-profile-save-every", "30", "--dump-routing", $routing, "--stats", "--max-running", "1")
$allArgs = @($Model) + $serveFlags
if ($ServeArgs) { $allArgs += ($ServeArgs -split ' ') }

Write-Host "Starting server: $Basalt serve $allArgs"
$p = Start-Process -FilePath $Basalt -ArgumentList (@("serve") + $allArgs) `
     -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru -NoNewWindow

# Readiness: TCP connect loop (no invented HTTP routes).
$ready = $false
$deadline = (Get-Date).AddSeconds($ReadyTimeoutSec)
while ((Get-Date) -lt $deadline) {
    if ($p.HasExited) { break }
    $portMatch = [regex]::Match(($ServeArgs + " " + ($allArgs -join " ")), "(?i)--port[= ]+(\d+)")
    $port = if ($portMatch.Success) { [int]$portMatch.Groups[1].Value } else { 0 }
    if ($port -gt 0) {
        try {
            $c = New-Object System.Net.Sockets.TcpClient
            $c.Connect("127.0.0.1", $port)
            if ($c.Connected) { $ready = $true; $c.Close(); break }
        } catch { Start-Sleep -Seconds 2 }
    } else {
        # No confirmed port flag: wait for the log to show the session is up, then proceed.
        if ((Test-Path $log) -and ((Get-Content $log -Raw -ErrorAction SilentlyContinue) -match "session is up|listening|server")) { $ready = $true; break }
        Start-Sleep -Seconds 2
    }
}
if (-not $ready) {
    Write-Host "STATUS: server did not become ready (port flag not confirmed?). Server log: $log"
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    exit 3
}
Write-Host "Server ready (pid $($p.Id)). Sending workloads sequentially..."

$transcripts = @()
foreach ($w in $workloads) {
    $body = @{
        model = "local"
        messages = @(@{ role = "user"; content = $w.prompt })
        max_tokens = 512
        temperature = 0.0
    } | ConvertTo-Json -Depth 5
    $out = Join-Path $runDir ("http-" + $w.name + ".json")
    Write-Host ("  workload: " + $w.name)
    # Endpoint source: serve/api/openai.py (OpenAI-compatible /v1/chat/completions).
    curl.exe -sS -m $HttpTimeoutSec -H "Content-Type: application/json" -d $body `
        "http://127.0.0.1:8080/v1/chat/completions" -o $out 2>> "$log.err"
    if ($LASTEXITCODE -ne 0) { Write-Host ("    HTTP FAILED exit=$LASTEXITCODE (confirm port with serve --help and via -ServeArgs); see $log.err") }
    $transcripts += $out
    Start-Sleep -Seconds 2
}

# Graceful-enough stop: profile saves are atomic (tmp+rename, src/core/expert_cache.cpp write_expert_profile)
# and periodic (--expert-profile-save-every 30), so a terminate after the runs keeps the saved profile valid.
# routing.bin is buffered: the tail may be lost on terminate - acceptable for frequency analysis; note it.
Start-Sleep -Seconds 5
if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
Start-Sleep -Seconds 2

Write-Host "=== trace collection finished ==="
Write-Host "Profile : $prof  $(if (Test-Path $prof) {'(present)'} else {'(MISSING - check serve.log)'})"
Write-Host "Routing : $routing  $(if (Test-Path $routing) {'(present)'} else {'(MISSING - needs expert pool; do not pass --no-pool)'})"
Write-Host "Log     : $log"
Write-Host "Next: python tools\analyze_expert_profile.py prof $prof"
Write-Host "      python tools\analyze_expert_profile.py routing $routing --nl 40 --ne 256 --make-prof $runDir\experimental.prof"
Write-Host "Status: traces = MEASURED artifacts; analysis conclusions stay HYPOTHESIS until A/B on identical workloads."
