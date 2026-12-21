# scripts/collect-expert-trace.ps1 - Stage 3: expert-usage trace collection (repaired 2026-12-21).
#
# One authoritative endpoint: $ServerHost:$Port -> $BaseUrl is used for the TCP readiness check,
# every HTTP request and the printed diagnostics. Nothing hardcodes another port. The serve port
# flag is passed as --port <Port> (data/flags.toml: port, scope=server, default 8080) unless
# ServeArgs already carries one - Port remains authoritative for $BaseUrl either way.
# (The parameter is NOT named $Host: that is an automatic PowerShell variable Write-Host needs.)
#
# Only existing engine/server flags are used (verified in data/flags.toml):
#   --expert-profile-save P        learned profile: saved on QUIT and every
#                                  --expert-profile-save-every MIN (MINUTES, default 10) BETWEEN requests;
#                                  a start with P present loads it as the prior (load/model.cpp)
#   --dump-routing PATH            record = i32 layer, i32 k, k*i32 ids, k*f32 weights (engine_local.cpp)
#   --stats, --max-running 1, --port N (server option)
# Profile saves are atomic (tmp+rename). This script NEVER kills a server: when graceful shutdown is
# not scriptable it leaves the process running and prints the PID + manual stop instructions, so
# buffered trace output is not truncated. A server already listening on the port is never touched.
#
# Trace completeness: a workload counts as completed only if HTTP status is 2xx, the body is valid
# JSON with a non-empty choice (content or tool_calls), and the trace artifacts (.prof, routing.bin)
# exist at the end. Failures keep their exact response bodies and make the exit nonzero.
#
# Compatible with Windows PowerShell 5.1 and pwsh 7 (no ternary, no -SkipHttpErrorCheck).
param(
    [string]$Model = "",              # empty = presets/qwen4-5070.json models[0].model
    [string]$ApiModel = "",           # empty = models[0].alias from the same preset
    [string]$Basalt = "bin\basalt.exe",
    [string]$Preset = "presets/qwen4-5070.json",
    [string]$OutRoot = "bench-results/expert-trace",
    [string]$ServerHost = "127.0.0.1",
    [int]$Port = 8080,
    [string[]]$ServeArgs = @(),       # extra serve words as an ARRAY (never split on spaces)
    [int]$ReadyTimeoutSec = 180,
    [int]$HttpTimeoutSec = 300,
    [int]$SaveEveryMinutes = 1,
    [int]$SaveWaitSec = 90
)
$ErrorActionPreference = "Continue"
if ($PSScriptRoot) { Set-Location (Split-Path -Parent $PSScriptRoot) }

function Resolve-PresetField([string]$presetPath, [string]$field) {
    if (-not (Test-Path -LiteralPath $presetPath)) { throw "preset not found: $presetPath" }
    $text = Get-Content -LiteralPath $presetPath -Raw -Encoding UTF8
    $text = ($text -split "`n" | ForEach-Object { if ($_ -match '^\s*//') { '' } else { $_ } }) -join "`n"
    $j = $text | ConvertFrom-Json
    $v = $j.models[0].$field
    if (-not $v) { throw "preset $presetPath has models[0].$field" }
    return "$v"
}

# ---- setup guards (exit 2) ---------------------------------------------------
$BaseUrl = "http://${ServerHost}:$Port"
if (-not $Model) {
    try {
        $rel = Resolve-PresetField $Preset "model"
        $base = Split-Path -Parent (Resolve-Path -LiteralPath $Preset)
        $Model = [IO.Path]::GetFullPath((Join-Path $base $rel))
    } catch { Write-Host "STATUS: SETUP FAILED - $($_.Exception.Message)"; exit 2 }
}
$Model = [IO.Path]::GetFullPath($Model)
if (-not $ApiModel) {
    try { $ApiModel = Resolve-PresetField $Preset "alias" } catch { $ApiModel = "qwen4-5070" }
}
if (-not (Test-Path -LiteralPath $Model)) {
    Write-Host "STATUS: BLOCKED - model not found: $Model (identity from preset $Preset; USER VERIFICATION PENDING)"
    exit 2
}
if (-not (Test-Path -LiteralPath $Basalt)) {
    Write-Host "STATUS: BLOCKED - engine not found: $Basalt (build first: cmake --workflow --preset qwen4-5070)"
    exit 2
}

# ---- refuse to touch a server that is already there --------------------------
$busy = $false
try {
    $c = New-Object System.Net.Sockets.TcpClient
    $c.Connect($ServerHost, $Port)
    if ($c.Connected) { $busy = $true; $c.Close() }
} catch { }
if ($busy) {
    Write-Host "STATUS: SETUP FAILED - something already listens on $BaseUrl."
    Write-Host "A pre-existing server is never touched by this script. Stop it yourself if it is yours,"
    Write-Host "or rerun with -Port <free port> (that port is then used for readiness AND requests)."
    exit 2
}

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$runDir = Join-Path $OutRoot $stamp
$n = 1
while (Test-Path -LiteralPath $runDir) { $runDir = Join-Path $OutRoot ("{0}-{1}" -f $stamp, $n); $n++ }
New-Item -ItemType Directory -Force -Path $runDir | Out-Null
$prof = Join-Path $runDir "swift-expert.prof"
$routing = Join-Path $runDir "routing.bin"
$log = Join-Path $runDir "serve.log"
$logErr = Join-Path $runDir "serve.stderr.log"
$manifestPath = Join-Path $runDir "manifest.jsonl"

$gitRev = ""
try { $gitRev = (git rev-parse --short HEAD 2>$null | Out-String).Trim() } catch { }

# ---- fixed Windows-relevant workloads (bounded, read-only, reproducible) -----
$w = @(
    @{ id = "w01-cpp-inspect"; tools = $false; prompt =
        "Read this C++ code and explain the bug in under 80 words. Answer only, do not run commands.`n`n" +
        "std::string* make() { std::string s = `"ok`"; return &s; }`nint main() { std::string* p = make(); return p->size(); }" },
    @{ id = "w02-cuda-inspect"; tools = $false; prompt =
        "Read this CUDA kernel fragment and name the race in under 80 words. Answer only, do not run commands.`n`n" +
        "__shared__ int tile[256];`nint i = threadIdx.x;`ntile[i] = i * 2;`nint v = tile[(i + 1) % 256];`nout[i] = v;" },
    @{ id = "w03-python-debug"; tools = $false; prompt =
        "Find the bug in this Python function in under 60 words and give the fixed line. Answer only.`n`n" +
        "def append_item(item, bucket=[]):`n    bucket.append(item)`n    return bucket" },
    @{ id = "w04-multi-file-nav"; tools = $false; prompt =
        "Given this repo tree, list the files to edit to add a `depth` parameter to parse(). Answer with file names only.`n" +
        "src/core/parse.cpp (defines parse)`ninclude/core/parse.h (declares parse)`nsrc/cli/main.cpp (calls parse)`ntests/parse_test.cpp (calls parse)`nREADME.md" },
    @{ id = "w05-build-investigation"; tools = $false; prompt =
        "What is wrong with this CMake snippet? One sentence, then the fix. Answer only.`n`n" +
        "add_executable(app main.cpp)`ntarget_link_libraries(mylib)`nadd_library(mylib STATIC lib.cpp)" },
    @{ id = "w06-ps-planning"; tools = $false; prompt =
        "Write non-destructive PowerShell commands to: list the top 5 processes by working-set memory and export them to a CSV on the Desktop. Commands only, one per line. Do not delete or stop anything." },
    @{ id = "w07-refactor"; tools = $false; prompt =
        "Refactor this function for clarity without changing behavior; return code only.`n`n" +
        "def calc(xs):`n    t = 0`n    for x in xs:`n        if x > 0:`n            t = t + x * 2`n        else:`n            t = t + 1`n    return t" },
    @{ id = "w08-tool-calling"; tools = $true; prompt =
        "Call the provided get_file_info tool for path C:/Windows/win.ini. Do not answer in text; use the tool." },
    @{ id = "w09-multistep-debug"; tools = $false; prompt =
        "A Windows service starts and exits with code 3. List a 4-step read-only diagnostic plan (no changes). Steps only." },
    @{ id = "w10-perf-analysis"; tools = $false; prompt =
        "Given: decode 45 tok/s, PLE host phase 12 ms/token, PCIe expert reads 38% of misses, RAM 29/32 GB. Which bottleneck is most likely and what single measurement would confirm it? Two sentences." }
)
$toolsJson = '[{"type":"function","function":{"name":"get_file_info","description":"Return size and type of a file","parameters":{"type":"object","properties":{"path":{"type":"string"}},"required":["path"]}}}]'

# ---- HTTP helper: status + body always captured (5.1 and 7 shapes) ----------
# pwsh 7 disposes the response before a thrown error reaches the catch block, so non-2xx must be
# read without throwing (-SkipHttpErrorCheck); Windows PowerShell 5.1 has no such parameter and
# raises WebException whose response stream is still readable in the catch.
function Invoke-ChatRequest([string]$url, [string]$bodyJson, [int]$timeoutSec) {
    $res = @{ status = 0; body = ""; error = ""; ms = 0 }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $isCore = $PSVersionTable.PSVersion.Major -ge 6
    try {
        if ($isCore) {
            $resp = Invoke-WebRequest -Uri $url -Method Post -Body $bodyJson `
                     -ContentType 'application/json; charset=utf-8' -TimeoutSec $timeoutSec `
                     -UseBasicParsing -SkipHttpErrorCheck
            $res.status = [int]$resp.StatusCode
            $res.body = "$($resp.Content)"
        } else {
            $resp = Invoke-WebRequest -Uri $url -Method Post -Body $bodyJson `
                     -ContentType 'application/json; charset=utf-8' -TimeoutSec $timeoutSec -UseBasicParsing
            $res.status = [int]$resp.StatusCode
            $res.body = "$($resp.Content)"
        }
    } catch {
        $ex = $_.Exception
        if ((-not $isCore) -and $ex.PSObject.Properties['Response'] -and $ex.Response) {
            try { $res.status = [int]$ex.Response.StatusCode } catch { $res.status = 0 }
            try {
                $sr = New-Object System.IO.StreamReader($ex.Response.GetResponseStream())
                $res.body = $sr.ReadToEnd()
                $sr.Dispose()
            } catch { $res.body = "" }
        } else {
            $res.error = $ex.Message
        }
    }
    $sw.Stop(); $res.ms = $sw.ElapsedMilliseconds
    return $res
}

# ---- start server (pre-quoted argument line; Start-Process does not quote) ---
$saveProf = $prof -replace '\\', '/'
$saveRouting = $routing -replace '\\', '/'
$argList = @("serve", $Model,
             "--expert-profile-save", $saveProf,
             "--expert-profile-save-every", "$SaveEveryMinutes",
             "--dump-routing", $saveRouting,
             "--stats", "--max-running", "1")
$hasPort = $false
foreach ($a in $ServeArgs) { if ($a -eq "--port" -or $a -like "--port=*") { $hasPort = $true } }
if (-not $hasPort) { $argList += @("--port", "$Port") }
if ($ServeArgs) { $argList += $ServeArgs }
$argLine = ($argList | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
$cmdRecord = Join-Path $runDir "serve.command.txt"
("({0}) {1} {2}" -f (Get-Date -Format o), $Basalt, $argLine) | Out-File -Encoding utf8 $cmdRecord

Write-Host "Starting: $Basalt $argLine"
Write-Host "Endpoint (authoritative): $BaseUrl"
$p = Start-Process -FilePath $Basalt -ArgumentList $argLine `
     -RedirectStandardOutput $log -RedirectStandardError $logErr -PassThru -NoNewWindow
$pidLine = "server pid: $($p.Id)  endpoint: $BaseUrl"
$pidLine | Out-File -Encoding utf8 (Join-Path $runDir "server.pid.txt")

# ---- readiness: TCP to the SAME Host:Port as every request -------------------
$ready = $false
$deadline = (Get-Date).AddSeconds($ReadyTimeoutSec)
while ((Get-Date) -lt $deadline) {
    $p.Refresh()
    if ($p.HasExited) { break }
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $c.Connect($ServerHost, $Port)
        if ($c.Connected) { $ready = $true; $c.Close(); break }
    } catch { Start-Sleep -Seconds 2 }
}
if (-not $ready) {
    $p.Refresh()
    if ($p.HasExited) {
        Write-Host "STATUS: FAILED - server exited with code $($p.ExitCode) before becoming ready. See $log / $logErr"
    } else {
        Write-Host "STATUS: FAILED - server not ready within ${ReadyTimeoutSec}s on $BaseUrl."
        Write-Host "Server LEFT RUNNING (never force-killed). PID $($p.Id). Stop it manually:"
        Write-Host "  Ctrl+C in this console, or: taskkill /PID $($p.Id)   (add /F only if you accept a possibly truncated routing.bin)"
    }
    exit 3
}
Write-Host "Server ready: pid $($p.Id) on $BaseUrl"

# ---- workloads ---------------------------------------------------------------
$manifest = New-Object System.Collections.Generic.List[string]
$failures = 0
$i = 0
foreach ($wk in $w) {
    $i++
    $id = $wk.id
    $promptHash = (Get-FileHash -InputStream ([IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($wk.prompt))) -Algorithm SHA256).Hash.ToLower()
    $bodyObj = @{ model = $ApiModel; messages = @(@{ role = "user"; content = $wk.prompt }); temperature = 0.0; max_tokens = 512 }
    if ($wk.tools) { $bodyObj.tools = ($toolsJson | ConvertFrom-Json) }
    $bodyJson = $bodyObj | ConvertTo-Json -Depth 8
    $url = "$BaseUrl/v1/chat/completions"     # route verified: serve/handler.py:41,791
    Write-Host "[$i/$($w.Count)] $id ..."
    $r = Invoke-ChatRequest $url $bodyJson $HttpTimeoutSec
    $respFile = Join-Path $runDir "http-$id.json"
    Set-Content -LiteralPath $respFile -Value "$($r.body)" -Encoding UTF8

    $completed = $false
    $reason = ""
    $toolCalls = $false
    if ($r.error) { $reason = "transport error: $($r.error)" }
    elseif ($r.status -lt 200 -or $r.status -ge 300) { $reason = "HTTP $($r.status); body preserved in http-$id.json" }
    elseif ([string]::IsNullOrWhiteSpace($r.body)) { $reason = "empty response body" }
    else {
        try {
            $j = $r.body | ConvertFrom-Json
            $choiceCount = @($j.choices).Count
            if ($choiceCount -eq 0) { $reason = "JSON has no choices" }
            else {
                $msg = $j.choices[0].message
                $hasContent = $false
                $hasTools = $false
                if ($msg -and $msg.content -and ("$($msg.content)".Trim().Length -gt 0)) { $hasContent = $true }
                if ($msg -and $msg.tool_calls -and @($msg.tool_calls).Count -gt 0) { $hasTools = $true }
                $toolCalls = $hasTools
                if ($hasContent -or $hasTools) { $completed = $true }
                else { $reason = "neither content nor tool_calls in choices[0]" }
            }
        } catch { $reason = "invalid JSON: $($_.Exception.Message)" }
    }
    $completedStr = "false"
    if ($completed) { $completedStr = "true" }
    $toolStr = "false"
    if ($toolCalls) { $toolStr = "true" }
    $reasonSafe = ($reason -replace '\\', '\\\\' -replace '"', "'")
    $manifest.Add(('{{"workload":"{0}","prompt_sha256":"{1}","http_status":{2},"completed":{3},"tool_calls":{4},"latency_ms":{5},"reason":"{6}","response":"http-{0}.json"}}' -f `
        $id, $promptHash, $r.status, $completedStr, $toolStr, $r.ms, $reasonSafe))
    if (-not $completed) { $failures++ }
    Start-Sleep -Seconds 1
}
$manifest | ForEach-Object { $_ | Out-File -Append -Encoding utf8 $manifestPath }

# ---- ensure the periodic profile save actually happened ----------------------
# Saves fire between requests every SaveEveryMinutes MINUTES (flags.toml), so issue small
# trigger requests until the file appears; bounded by SaveWaitSec.
$triggers = 0
$swSave = [System.Diagnostics.Stopwatch]::StartNew()
while (-not (Test-Path -LiteralPath $prof) -and $swSave.Elapsed.TotalSeconds -lt $SaveWaitSec) {
    $triggers++
    $bodyJson = (@{ model = $ApiModel; messages = @(@{ role = "user"; content = "ping" }); max_tokens = 1; temperature = 0.0 } | ConvertTo-Json -Depth 8)
    $null = Invoke-ChatRequest "$BaseUrl/v1/chat/completions" $bodyJson 60
    Start-Sleep -Seconds 5
}
$profOk = Test-Path -LiteralPath $prof
$routingOk = (Test-Path -LiteralPath $routing) -and ((Get-Item -LiteralPath $routing).Length -gt 0)
if (-not $profOk) { $failures++ }
if (-not $routingOk) { $failures++ }

# ---- summary + NO KILL: leave the server running, print manual stop ----------
$gitLine = "unknown"
if ($gitRev) { $gitLine = $gitRev }
$profTxt = "MISSING"
if ($profOk) { $profTxt = "present" }
$routingTxt = "MISSING/empty"
if ($routingOk) { $routingTxt = "present" }
@(
    "# Expert trace $stamp",
    "- model: ``$Model``   alias/api model: ``$ApiModel``   runtime build: ``$gitLine``",
    "- endpoint (readiness AND requests): ``$BaseUrl``   serve port flag: --port $Port",
    "- server PID: $($p.Id) - LEFT RUNNING on purpose (no force-kill; buffered routing.bin is not truncated)",
    "- manual stop: Ctrl+C in this console, or ``taskkill /PID $($p.Id)`` (``/F`` last resort: routing.bin tail may be lost; .prof saves are periodic+atomic)",
    "- artifacts: swift-expert.prof=$profTxt, routing.bin=$routingTxt, manifest.jsonl ($($w.Count) workloads, $failures failure(s)), serve.command.txt, http-*.json",
    "- save-trigger requests sent: $triggers (periodic saves are evaluated between requests)",
    "- workloads are fixed, bounded, read-only; prompt hashes in manifest.jsonl"
) | Out-File -Encoding utf8 (Join-Path $runDir "summary.md")

Write-Host ""
Write-Host "Trace dir: $runDir"
Write-Host "Workloads failed: $failures ; profile: $profOk ; routing: $routingOk"
Write-Host $pidLine
if ($failures -gt 0) {
    Write-Host "STATUS: FAILED - $failures required item(s) failed; see manifest.jsonl and http-*.json"
    exit 1
}
Write-Host "STATUS: OK - traces produced. Analyze with: python tools/analyze_expert_profile.py prof `"$prof`""
exit 0
