# scripts/collect-expert-trace.ps1 - Stage 3: expert-usage trace collection (repaired 2026-12-21).
#
# One authoritative endpoint: $ServerHost:$Port -> $BaseUrl is used for the TCP readiness check,
# every HTTP request and the printed diagnostics. Nothing hardcodes another port. The serve port
# flag is ALWAYS passed as --port <Port> (data/flags.toml: port, scope=server, default 8080) and
# -Port is the SINGLE source of the port (code review fix #4): a ServeArgs entry of --port or
# --port=N is a setup failure (exit 2), never a silent second source that could disagree with
# $BaseUrl. (The parameter is NOT named $Host: that is an automatic PowerShell variable
# Write-Host needs.)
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
#   * A workload that requires a tool call (w08) must return a REAL tool_call: non-empty
#     tool_calls with function.name == the required tool, function.arguments a NON-EMPTY JSON
#     STRING whose object carries a non-empty STRING path exactly equal to the workload's
#     expectPath (C:/Windows/win.ini). Plain text, a wrong tool name, non-JSON / {} / empty
#     string / number arguments, or a wrong path are FAILURES, never a pass
#     (code review fix #3).
#   * The .prof must be (re)written AT OR AFTER the START of the LAST workload - a profile
#     saved earlier in the run does not reflect the final state and fails the experiment;
#     bounded ping triggers force the periodic save to fire after the last workload.
#   * Every parameter the Swift preset specifies (model, gpu, kv, max-context, drafter, spec,
#     ple-io, vision, max-running, server port) is passed to serve EXPLICITLY - no implicit
#     engine/server defaults - and the effective command is recorded in serve.command.txt.
#
# Compatible with Windows PowerShell 5.1 and pwsh 7 (no ternary, no -SkipHttpErrorCheck).
param(
    [string]$Model = "",              # empty = presets/qwen4-5070.json models[0].model
    [string]$ApiModel = "",           # empty = models[0].alias from the same preset
    [string]$Basalt = "bin\basalt.exe",
    [string]$Preset = "presets/qwen4-5070.json",
    [string]$OutRoot = "bench-results/expert-trace",
    [string]$ServerHost = "127.0.0.1",
    [int]$Port = -1,                # -1 = preset server.port (explicit preset value; never a silent default)
    [string[]]$ServeArgs = @(),       # extra serve words as an ARRAY (never split on spaces)
    [int]$ReadyTimeoutSec = 180,
    [int]$HttpTimeoutSec = 300,
    [int]$SaveEveryMinutes = 1,
    [int]$SaveWaitSec = 90
)
$ErrorActionPreference = "Continue"
if ($PSScriptRoot) { Set-Location (Split-Path -Parent $PSScriptRoot) }

function Read-SwiftPreset([string]$presetPath) {
    # Every field the serve command needs must be present in the preset: a missing key is a
    # setup failure, never a silent engine/server default (review: exclude implicit defaults).
    if (-not (Test-Path -LiteralPath $presetPath)) { throw "preset not found: $presetPath" }
    $text = Get-Content -LiteralPath $presetPath -Raw -Encoding UTF8
    $text = ($text -split "`n" | ForEach-Object { if ($_ -match '^\s*//') { '' } else { $_ } }) -join "`n"
    $j = $text | ConvertFrom-Json
    $m0 = $j.models[0]
    if (-not $m0) { throw "preset $presetPath has models[0]" }
    foreach ($f in @("model", "alias", "gpu", "max-running", "vision", "kv", "max-context", "drafter", "spec", "ple-io")) {
        $v = $m0.$f
        if (-not $v -and $v -ne 0) { throw "preset $presetPath has models[0].$f" }
    }
    if (-not $j.server -or -not $j.server.port) { throw "preset $presetPath has server.port" }
    $base = Split-Path -Parent (Resolve-Path -LiteralPath $presetPath)
    return @{
        model      = [IO.Path]::GetFullPath((Join-Path $base $m0.model))
        alias      = "$($m0.alias)"
        gpu        = "$($m0.gpu)"
        maxRunning = "$($m0.'max-running')"
        vision     = "$($m0.vision)"
        kv         = "$($m0.kv)"
        maxContext = "$($m0.'max-context')"
        drafter    = "$($m0.drafter)"
        spec       = "$($m0.spec)"
        pleIo      = "$($m0.'ple-io')"
        port       = [int]$j.server.port
    }
}

# ---- setup guards (exit 2) ---------------------------------------------------
try { $PresetCfg = Read-SwiftPreset $Preset }
catch { Write-Host "STATUS: SETUP FAILED - $($_.Exception.Message)"; exit 2 }
if (-not $Model) { $Model = $PresetCfg.model }
$Model = [IO.Path]::GetFullPath($Model)
if (-not $ApiModel) { $ApiModel = $PresetCfg.alias }
if ($Port -lt 0) { $Port = $PresetCfg.port }
$BaseUrl = "http://${ServerHost}:$Port"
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
    @{ id = "w08-tool-calling"; tools = $true; requireTool = "get_file_info"; expectPath = "C:/Windows/win.ini"; prompt =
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
# Every Swift-preset parameter is passed explicitly (no implicit engine/server defaults):
# gpu, kv, max-context, drafter, spec, ple-io (entry), vision, max-running + port below.
$argList = @("serve", $Model,
             "--gpu", $PresetCfg.gpu,
             "--kv", $PresetCfg.kv,
             "--max-context", $PresetCfg.maxContext,
             "--drafter", $PresetCfg.drafter,
             "--spec", $PresetCfg.spec,
             "--ple-io", $PresetCfg.pleIo,
             "--vision", $PresetCfg.vision,
             "--max-running", $PresetCfg.maxRunning,
             "--expert-profile-save", $saveProf,
             "--expert-profile-save-every", "$SaveEveryMinutes",
             "--dump-routing", $saveRouting,
             "--stats")
# Review fix #4: -Port is the SINGLE source of the port. A ServeArgs --port would give the
# engine a port that can disagree with $BaseUrl (readiness check, every request, diagnostics),
# so it is a setup failure (exit 2), never a silent override.
foreach ($a in $ServeArgs) {
    if ($a -eq "--port" -or $a -like "--port=*") {
        Write-Host "ERROR: ServeArgs must not carry --port ('$a'); -Port is the single port source"
        exit 2
    }
}
$argList += @("--port", "$Port")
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
# Review fix #3: the w08 path argument must be a non-empty STRING exactly equal to the
# expected path. Returns $null when valid, else the failure reason (never a silent pass:
# {}, a missing member, an empty string, a number or a wrong value all fail).
function Get-PathArgumentProblem([string]$argsRaw, [string]$expectedPath) {
    try { $obj = $argsRaw | ConvertFrom-Json } catch { return "tool_call arguments are not valid JSON: $argsRaw" }
    if ($null -eq $obj -or $obj -isnot [System.Management.Automation.PSCustomObject]) {
        return "tool_call arguments are not a JSON object: $argsRaw"
    }
    $prop = $obj.PSObject.Properties['path']
    if (-not $prop) { return "tool_call arguments have no 'path' member: $argsRaw" }
    if ($prop.Value -isnot [string]) { return "tool_call path is not a string: $($prop.Value)" }
    if ([string]::IsNullOrEmpty($prop.Value)) { return "tool_call path is an empty string" }
    if ($prop.Value -cne $expectedPath) { return "tool_call path '$($prop.Value)' != required '$expectedPath'" }
    return $null
}

$manifest = New-Object System.Collections.Generic.List[string]
$failures = 0
$i = 0
$lastWorkloadStart = $null
foreach ($wk in $w) {
    $i++
    if ($i -eq $w.Count) { $lastWorkloadStart = [DateTime]::UtcNow }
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
    $toolName = ""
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
                # real tool_call inspection: name + JSON-serializable arguments
                $toolArgsRaw = ""
                $toolArgsOk = $false
                if ($hasTools) {
                    $tc0 = @($msg.tool_calls)[0]
                    if ($tc0 -and $tc0.PSObject.Properties['function'] -and $tc0.function) {
                        if ($tc0.function.PSObject.Properties['name']) { $toolName = "$($tc0.function.name)" }
                        if ($tc0.function.PSObject.Properties['arguments']) { $toolArgsRaw = "$($tc0.function.arguments)" }
                    }
                    if ($toolArgsRaw -ne "") {
                        try { $null = $toolArgsRaw | ConvertFrom-Json; $toolArgsOk = $true } catch { $toolArgsOk = $false }
                    }
                }
                if ($wk.ContainsKey('requireTool') -and $wk.requireTool) {
                    # this workload must produce a REAL tool call - plain text never passes
                    if (-not $hasTools) {
                        if ($hasContent) { $reason = "plain text response, but a real tool_call '$($wk.requireTool)' was required" }
                        else { $reason = "neither content nor tool_calls in choices[0]" }
                    } elseif ($toolName -ne $wk.requireTool) {
                        $reason = "tool_call name '$toolName' != required '$($wk.requireTool)'"
                    } elseif (-not $toolArgsOk) {
                        $reason = "tool_call '$toolName' arguments are not valid JSON: $toolArgsRaw"
                    } elseif ($wk.ContainsKey('expectPath') -and $wk.expectPath) {
                        # review fix #3: a required path argument must be a non-empty string
                        # with the exact expected value - {}, empty, number or wrong = FAIL
                        $pathProblem = Get-PathArgumentProblem $toolArgsRaw $wk.expectPath
                        if ($pathProblem) { $reason = $pathProblem } else { $completed = $true }
                    } else { $completed = $true }
                } else {
                    if ($hasContent -or $hasTools) { $completed = $true }
                    else { $reason = "neither content nor tool_calls in choices[0]" }
                }
            }
        } catch { $reason = "invalid JSON: $($_.Exception.Message)" }
    }
    # Review fix #6: ONE serializer builds every manifest line (ordered hashtable ->
    # ConvertTo-Json -Compress). No hand-escaped JSON: quotes and backslashes in reasons
    # or tool names round-trip exactly, and each entry is guaranteed valid JSON.
    $entry = [ordered]@{
        workload      = "$id"
        prompt_sha256 = "$promptHash"
        http_status   = [int]$r.status
        completed     = [bool]$completed
        tool_calls    = [bool]$toolCalls
        tool_name     = "$toolName"
        latency_ms    = [int64]$r.ms
        reason        = "$reason"
        response      = "http-$id.json"
    }
    $manifest.Add(($entry | ConvertTo-Json -Compress))
    if (-not $completed) { $failures++ }
    Start-Sleep -Seconds 1
}
$manifest | ForEach-Object { $_ | Out-File -Append -Encoding utf8 $manifestPath }

# ---- ensure the profile was (re)written AFTER the last workload --------------
# Saves fire between requests every SaveEveryMinutes MINUTES (flags.toml), so issue small
# trigger requests until the profile exists AND its mtime is at/after the start of the LAST
# workload (a profile saved earlier does not reflect the final state). Bounded by SaveWaitSec.
function Test-ProfUpdated {
    if (-not (Test-Path -LiteralPath $prof)) { return $false }
    if (-not $lastWorkloadStart) { return $false }
    return ((Get-Item -LiteralPath $prof).LastWriteTimeUtc -ge $lastWorkloadStart)
}
$triggers = 0
$swSave = [System.Diagnostics.Stopwatch]::StartNew()
while ((-not (Test-ProfUpdated)) -and $swSave.Elapsed.TotalSeconds -lt $SaveWaitSec) {
    $triggers++
    $bodyJson = (@{ model = $ApiModel; messages = @(@{ role = "user"; content = "ping" }); max_tokens = 1; temperature = 0.0 } | ConvertTo-Json -Depth 8)
    $null = Invoke-ChatRequest "$BaseUrl/v1/chat/completions" $bodyJson 60
    Start-Sleep -Seconds 5
}
$profExists = Test-Path -LiteralPath $prof
$profUpdated = Test-ProfUpdated
$profOk = $profUpdated    # exists-but-stale = failure, not a pass
$routingOk = (Test-Path -LiteralPath $routing) -and ((Get-Item -LiteralPath $routing).Length -gt 0)
if (-not $profOk) { $failures++ }
if (-not $routingOk) { $failures++ }

# ---- summary + NO KILL: leave the server running, print manual stop ----------
$gitLine = "unknown"
if ($gitRev) { $gitLine = $gitRev }
$profTxt = "MISSING"
if ($profOk) { $profTxt = "present, updated after last workload: YES" }
elseif ($profExists) { $profTxt = "present but NOT updated after last workload: NO (stale; save did not fire after the final workload)" }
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
Write-Host "Workloads failed: $failures ; profile updated after last workload: $profUpdated ; routing: $routingOk"
Write-Host $pidLine
if ($failures -gt 0) {
    Write-Host "STATUS: FAILED - $failures required item(s) failed; see manifest.jsonl and http-*.json"
    exit 1
}
Write-Host "STATUS: OK - traces produced. Analyze with: python tools/analyze_expert_profile.py prof `"$prof`""
exit 0
