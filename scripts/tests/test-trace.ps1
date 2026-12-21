# scripts/tests/test-trace.ps1 - deterministic tests for scripts/collect-expert-trace.ps1
# using the mock basalt server (no model, no GPU). Covers: configurable port + endpoint
# consistency, argv quoting (spaces), HTTP 400/500/badjson/empty/timeout handling,
# pre-existing server refusal (never touched), immediate-exit readiness failure,
# artifact completeness, no-force-kill (server left running), unique run dirs,
# explicit Swift-preset serve flags, .prof update-after-last-workload, and real
# tool-call validation (wrong name / bad JSON args / plain text / bad path = FAIL),
# single-source port (ServeArgs --port = exit 2), and serializer-built manifest.
$ErrorActionPreference = "Continue"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = Split-Path -Parent (Split-Path -Parent $here)
Set-Location $repo
$pass = 0; $fail = 0
$cleanupPids = @()
function Ok([string]$m)  { $script:pass++; Write-Host "  PASS: $m" }
function Bad([string]$m) { $script:fail++; Write-Host "  FAIL: $m" }
function Check([string]$m, [bool]$c) { if ($c) { Ok $m } else { Bad $m } }
function Check-Out([string]$m, [bool]$c, [hashtable]$r) { if ($c) { Ok $m } else { Bad $m; Write-Host "---- child output ----"; Write-Host $r.out; Write-Host "----------------------" } }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("trace-test-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

# engine copy in a directory with spaces
$engDir = Join-Path $tmp "engine dir (spaced)"
New-Item -ItemType Directory -Force -Path $engDir | Out-Null
Copy-Item (Join-Path $here "stub-basalt.sh") $engDir
Copy-Item (Join-Path $here "mock-basalt-server.py") $engDir
$stub = Join-Path $engDir "stub-basalt.sh"
& chmod +x $stub

$modelDir = Join-Path $tmp "model dir (test)"
New-Item -ItemType Directory -Force -Path $modelDir | Out-Null
$model = Join-Path $modelDir "Swift dummy.basalt"
Set-Content -LiteralPath $model -Value "not a real model" -Encoding ascii

function Q([string]$s) { return "'" + ($s -replace "'", "''") + "'" }
# Builds `& script ... ; exit $LASTEXITCODE` for pwsh -Command:
#  - parameter NAMES must be unquoted tokens, values always quoted;
#  - [string[]] params must be one array literal @('a','b') - space-separated values bind as ONE element.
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
function Invoke-Trace([hashtable]$env2, [object[]]$argz) {
    # comma lists do not unroll nested arrays: a nested @(...) would be string-joined with spaces
    $argz = @($argz | ForEach-Object { $_ })
    $saved = @{}
    foreach ($k in $env2.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, "$($env2[$k])") }
    try {
        $cmd = Build-Cmd (Join-Path $repo "scripts/collect-expert-trace.ps1") $argz
        Write-Host "child-cmd: $cmd"
        $out = & pwsh -NoProfile -Command $cmd 2>&1 | Out-String
        return @{ code = $LASTEXITCODE; out = $out }
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
}
function Test-Tcp([int]$port) {
    try { $c = New-Object System.Net.Sockets.TcpClient; $c.Connect("127.0.0.1", $port); $ok = $c.Connected; $c.Close(); return $ok } catch { return $false }
}
function Read-Pid([string]$runDir) {
    $f = Join-Path $runDir "server.pid.txt"
    if (-not (Test-Path -LiteralPath $f)) { return 0 }
    if ((Get-Content -LiteralPath $f -Raw) -match 'server pid:\s*(\d+)') { return [int]$Matches[1] }
    return 0
}
function Stop-Mock([int]$pid2) {
    if ($pid2 -gt 0) { try { Stop-Process -Id $pid2 -Force -ErrorAction Stop } catch { } }
}
# asserts that flag/value appear as ADJACENT ARGV lines in the mock's audit trail
function Test-ArgvPair([string]$infoText, [string]$flag, [string]$val) {
    $lines = @($infoText -split "`r?`n")
    for ($i = 0; $i -lt $lines.Count - 1; $i++) {
        if ($lines[$i] -eq "ARGV $flag" -and $lines[$i + 1] -eq "ARGV $val") { return $true }
    }
    return $false
}

$portBase = Get-Random -Minimum 18000 -Maximum 18900   # random: stale mocks from earlier runs must not collide

Write-Host "== case 1: happy path (ok) - exit 0, traces, endpoint consistency, server LEFT RUNNING =="
$p1 = $portBase + 1
$info1 = Join-Path $tmp "info1.txt"
$r = Invoke-Trace @{
    MOCK_MODE = "ok"; MOCK_INFO = $info1
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "trace out"), "-Port", "$p1",
     "-ServeArgs", @("--custom-note", "hello world"))
Check "exit code 0" ($r.code -eq 0)
Check "printed authoritative endpoint" ($r.out -match "http://127.0.0.1:$p1")
$dirs = @(Get-ChildItem -LiteralPath (Join-Path $tmp "trace out") -Directory)
Check "one run directory" ($dirs.Count -eq 1)
$rd = $dirs[0].FullName
$manifest = @(Get-Content -LiteralPath (Join-Path $rd "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
Check "10 workloads recorded" ($manifest.Count -eq 10)
Check "all workloads completed" (@($manifest | Where-Object { -not $_.completed }).Count -eq 0)
Check "prompt hashes present (64 hex)" (@($manifest | Where-Object { $_.prompt_sha256 -match '^[0-9a-f]{64}$' }).Count -eq 10)
Check "tool_calls seen for w08" (@($manifest | Where-Object { $_.workload -eq "w08-tool-calling" -and $_.tool_calls }).Count -eq 1)
Check "prof artifact present" (Test-Path -LiteralPath (Join-Path $rd "swift-expert.prof"))
Check "routing artifact present" ((Test-Path -LiteralPath (Join-Path $rd "routing.bin")) -and ((Get-Item (Join-Path $rd "routing.bin")).Length -gt 0))
Check "summary.md present" (Test-Path -LiteralPath (Join-Path $rd "summary.md"))
Check "serve.command.txt records --port" ((Get-Content -LiteralPath (Join-Path $rd "serve.command.txt") -Raw) -match "--port\s+$p1")
$info = Get-Content -LiteralPath $info1 -Raw
Check "mock argv received model path with spaces as ONE token" ($info -match ("ARGV " + [regex]::Escape($model)))
Check-Out "mock argv received 'hello world' as ONE token" ($info -match "ARGV hello world") @{out = $info}
# review fix #2: EVERY Swift-preset parameter passed to serve explicitly
Check "preset --gpu 0 explicit" (Test-ArgvPair $info "--gpu" "0")
Check "preset --kv int8 explicit" (Test-ArgvPair $info "--kv" "int8")
Check "preset --max-context 131072 explicit" (Test-ArgvPair $info "--max-context" "131072")
Check "preset --drafter dflash2 explicit" (Test-ArgvPair $info "--drafter" "dflash2")
Check "preset --spec 8 explicit" (Test-ArgvPair $info "--spec" "8")
Check "preset --ple-io direct explicit" (Test-ArgvPair $info "--ple-io" "direct")
Check "preset --vision off explicit" (Test-ArgvPair $info "--vision" "off")
Check "preset --max-running 1 explicit" (Test-ArgvPair $info "--max-running" "1")
# review fix #4: real tool_call validated (name recorded)
$w08_1 = @($manifest | Where-Object { $_.workload -eq "w08-tool-calling" })[0]
Check "w08 tool_name recorded as get_file_info" ($w08_1.tool_name -eq "get_file_info")
# review fix #6: the raw manifest line comes from ConvertTo-Json (field names, no hand escaping)
$raw1 = @(Get-Content -LiteralPath (Join-Path $rd "manifest.jsonl"))
Check "manifest lines built by the serializer (raw tool_name field)" (@($raw1 | Where-Object { $_ -match '"tool_name":"get_file_info"' }).Count -ge 1)
# review fix #3: .prof updated after the last workload
Check "summary: profile updated after last workload: YES" ((Get-Content -LiteralPath (Join-Path $rd "summary.md") -Raw) -match "updated after last workload: YES")
$listen = [regex]::Match($info, 'LISTEN (\d+)').Groups[1].Value
$reqHost = [regex]::Match($info, 'Host=127\.0\.0\.1:(\d+)').Groups[1].Value
Check "readiness port == request port ($listen vs $reqHost)" ($listen -eq "$p1" -and $reqHost -eq "$p1")
$serverPid = Read-Pid $rd
Check "server pid recorded" ($serverPid -gt 0)
Check "server LEFT RUNNING after script (no force-kill)" (Test-Tcp $p1)
Stop-Mock $serverPid
$cleanupPids += $serverPid

Write-Host "== case 2: pre-existing server on the port -> refused, never touched =="
$p2 = $portBase + 2
$info2 = Join-Path $tmp "info2.txt"
$pre = Start-Process -FilePath "python3" -ArgumentList ((Join-Path $here "mock-basalt-server.py") + " --port $p2") `
       -RedirectStandardOutput (Join-Path $tmp "pre.log") -RedirectStandardError (Join-Path $tmp "pre.err.log") -PassThru -NoNewWindow
$env:MOCK_MODE = "ok"; $env:MOCK_INFO = $info2
$waited = 0
while (-not (Test-Tcp $p2) -and $waited -lt 20) { Start-Sleep -Milliseconds 500; $waited++ }
$cleanupPids += $pre.Id
$r = Invoke-Trace @{
    MOCK_MODE = "ok"; MOCK_INFO = $info2
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o2"), "-Port", "$p2")
Check "exit code 2" ($r.code -eq 2)
Check "message says already listens" ($r.out -match "already listens")
$pre.Refresh()
Check "pre-existing server NOT killed" (-not $pre.HasExited)
Stop-Mock $pre.Id

Write-Host "== case 3: HTTP 400 -> failure, body preserved =="
$p3 = $portBase + 3
$r = Invoke-Trace @{
    MOCK_MODE = "http400"; MOCK_INFO = (Join-Path $tmp "info3.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o3"), "-Port", "$p3", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d3 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o3") -Directory)[0].FullName
$m3 = @(Get-Content -LiteralPath (Join-Path $d3 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
Check "no workload completed" (@($m3 | Where-Object { $_.completed }).Count -eq 0)
Check "reason records HTTP 400" ($m3[0].reason -match "HTTP 400")
Check "error body preserved" ((Get-Content -LiteralPath (Join-Path $d3 "http-w01-cpp-inspect.json") -Raw) -match "bad request mock")

Write-Host "== case 4: HTTP 500 -> failure =="
$p4 = $portBase + 4
$r = Invoke-Trace @{
    MOCK_MODE = "http500"; MOCK_INFO = (Join-Path $tmp "info4.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o4"), "-Port", "$p4", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d4 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o4") -Directory)[0].FullName
$m4 = @(Get-Content -LiteralPath (Join-Path $d4 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
Check "reason records HTTP 500" ($m4[0].reason -match "HTTP 500")

Write-Host "== case 5: invalid JSON -> failure =="
$p5 = $portBase + 5
$r = Invoke-Trace @{
    MOCK_MODE = "badjson"; MOCK_INFO = (Join-Path $tmp "info5.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o5"), "-Port", "$p5", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d5 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o5") -Directory)[0].FullName
$m5 = @(Get-Content -LiteralPath (Join-Path $d5 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
Check "reason records invalid JSON" ($m5[0].reason -match "invalid JSON")

Write-Host "== case 6: empty body -> failure =="
$p6 = $portBase + 6
$r = Invoke-Trace @{
    MOCK_MODE = "empty"; MOCK_INFO = (Join-Path $tmp "info6.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o6"), "-Port", "$p6", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d6 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o6") -Directory)[0].FullName
$m6 = @(Get-Content -LiteralPath (Join-Path $d6 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
Check "reason records empty body" ($m6[0].reason -match "empty response body")

Write-Host "== case 7: request timeout -> failure (slow mock) =="
$p7 = $portBase + 7
$r = Invoke-Trace @{
    MOCK_MODE = "slow"; MOCK_INFO = (Join-Path $tmp "info7.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o7"), "-Port", "$p7",
     "-HttpTimeoutSec", "2", "-SaveWaitSec", "3")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d7 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o7") -Directory)[0].FullName
$m7 = @(Get-Content -LiteralPath (Join-Path $d7 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
Check "no workload completed under timeout" (@($m7 | Where-Object { $_.completed }).Count -eq 0)
$pre7 = [regex]::Match((Get-Content -LiteralPath (Join-Path $d7 "server.pid.txt") -Raw), 'server pid:\s*(\d+)').Groups[1].Value
if ($pre7) { Stop-Mock ([int]$pre7) }   # our own mock from this case

Write-Host "== case 8: server exits immediately -> readiness failure exit 3, no hang =="
$p8 = $portBase + 8
$r = Invoke-Trace @{
    MOCK_MODE = "exit-now"; MOCK_INFO = (Join-Path $tmp "info8.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o8"), "-Port", "$p8", "-ReadyTimeoutSec", "15")
Check "exit code 3" ($r.code -eq 3)
Check "message names early exit" ($r.out -match "exited with code")

Write-Host "== case 9: ok-late - save-wait loop produces the profile via trigger request =="
$p9 = $portBase + 9
$r = Invoke-Trace @{
    MOCK_MODE = "ok-late"; MOCK_INFO = (Join-Path $tmp "info9.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o9"), "-Port", "$p9", "-SaveWaitSec", "30")
Check "exit code 0" ($r.code -eq 0)
$d9 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o9") -Directory)[0].FullName
Check "profile produced by trigger loop" (Test-Path -LiteralPath (Join-Path $d9 "swift-expert.prof"))
Check "summary reports trigger requests" ((Get-Content -LiteralPath (Join-Path $d9 "summary.md") -Raw) -match "save-trigger requests sent: [1-9]")
$pid9 = Read-Pid $d9
Check "server still running after ok-late" (Test-Tcp $p9)
Stop-Mock $pid9

Write-Host "== case 10: w08 plain text (no real tool_call) -> FAIL, others OK =="
$p10 = $portBase + 10
$r = Invoke-Trace @{
    MOCK_MODE = "w08-text"; MOCK_INFO = (Join-Path $tmp "info10.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o10"), "-Port", "$p10", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d10 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o10") -Directory)[0].FullName
$m10 = @(Get-Content -LiteralPath (Join-Path $d10 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
$w10 = @($m10 | Where-Object { $_.workload -eq "w08-tool-calling" })[0]
Check "w08 NOT completed (plain text never passes)" (-not $w10.completed)
Check "reason records plain-text failure" ($w10.reason -match "plain text")
Check "w08 tool_calls false" (-not $w10.tool_calls)
Check "the other 9 workloads completed" (@($m10 | Where-Object { $_.workload -ne "w08-tool-calling" -and -not $_.completed }).Count -eq 0)
$pid10 = Read-Pid $d10
if (Test-Tcp $p10) { Stop-Mock $pid10 }

Write-Host "== case 11: w08 wrong tool name -> FAIL =="
$p11 = $portBase + 11
$r = Invoke-Trace @{
    MOCK_MODE = "w08-wrong-tool"; MOCK_INFO = (Join-Path $tmp "info11.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o11"), "-Port", "$p11", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d11 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o11") -Directory)[0].FullName
$m11 = @(Get-Content -LiteralPath (Join-Path $d11 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
$w11 = @($m11 | Where-Object { $_.workload -eq "w08-tool-calling" })[0]
Check "w08 NOT completed (wrong name fails)" (-not $w11.completed)
Check "reason records the name mismatch" ($w11.reason -match "name")
Check "tool_name recorded as read_file" ($w11.tool_name -eq "read_file")
$pid11 = Read-Pid $d11
if (Test-Tcp $p11) { Stop-Mock $pid11 }

Write-Host "== case 12: w08 tool arguments not valid JSON -> FAIL =="
$p12 = $portBase + 12
$r = Invoke-Trace @{
    MOCK_MODE = "w08-bad-args"; MOCK_INFO = (Join-Path $tmp "info12.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o12"), "-Port", "$p12", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d12 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o12") -Directory)[0].FullName
$m12 = @(Get-Content -LiteralPath (Join-Path $d12 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
$w12 = @($m12 | Where-Object { $_.workload -eq "w08-tool-calling" })[0]
Check "w08 NOT completed (bad args fail)" (-not $w12.completed)
Check "reason records invalid JSON arguments" ($w12.reason -match "not valid JSON")
Check "tool_name still get_file_info" ($w12.tool_name -eq "get_file_info")
# review fix #6: embedded double quotes round-trip verbatim (the old hand-escaped
# format turned them into single quotes); the line must still parse as JSON
Check "reason keeps embedded double quotes verbatim" ($w12.reason -match 'not-json "quoted"')
$raw12 = @(Get-Content -LiteralPath (Join-Path $d12 "manifest.jsonl") | Where-Object { $_.Trim() })
$allJson = $true
foreach ($ln in $raw12) { try { $null = $ln | ConvertFrom-Json } catch { $allJson = $false } }
Check "every manifest line valid JSON despite embedded quotes" ($allJson)
$pid12 = Read-Pid $d12
if (Test-Tcp $p12) { Stop-Mock $pid12 }

Write-Host "== case 13: profile exists but NOT updated after last workload -> FAIL =="
$p13 = $portBase + 13
$r = Invoke-Trace @{
    MOCK_MODE = "stale-prof"; MOCK_INFO = (Join-Path $tmp "info13.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o13"), "-Port", "$p13", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d13 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o13") -Directory)[0].FullName
Check "stale profile file exists (the defect is staleness, not absence)" (Test-Path -LiteralPath (Join-Path $d13 "swift-expert.prof"))
Check "summary records NOT updated (NO)" ((Get-Content -LiteralPath (Join-Path $d13 "summary.md") -Raw) -match "updated after last workload: NO")
Check "stdout says updated: False" ($r.out -match "updated after last workload: False")
$pid13 = Read-Pid $d13
if (Test-Tcp $p13) { Stop-Mock $pid13 }

Write-Host "== case 14: ServeArgs --port conflicts with -Port -> setup failure exit 2 (fix #4) =="
$info14 = Join-Path $tmp "info14.txt"
$r = Invoke-Trace @{
    MOCK_MODE = "ok"; MOCK_INFO = $info14
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o14"), "-Port", "$($portBase + 14)",
     "-ServeArgs", @("--port", "$($portBase + 15)"), "-SaveWaitSec", "5")
Check-Out "exit code 2" ($r.code -eq 2) $r
Check "message names the single port source" ($r.out -match "single port source")
Check "refused before Starting (no serve process launched)" ($r.out -notmatch "Starting:")
Check "mock never reached (no audit trail)" (-not (Test-Path -LiteralPath $info14))

Write-Host "== case 15: w08 path argument empty string -> FAIL (fix #3) =="
$p15 = $portBase + 15
$r = Invoke-Trace @{
    MOCK_MODE = "w08-path-empty"; MOCK_INFO = (Join-Path $tmp "info15.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o15"), "-Port", "$p15", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d15 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o15") -Directory)[0].FullName
$m15 = @(Get-Content -LiteralPath (Join-Path $d15 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
$w15 = @($m15 | Where-Object { $_.workload -eq "w08-tool-calling" })[0]
Check "w08 NOT completed (empty path fails)" (-not $w15.completed)
Check "reason records the empty path" ($w15.reason -match "empty string")
Check "the other 9 workloads completed" (@($m15 | Where-Object { $_.workload -ne "w08-tool-calling" -and -not $_.completed }).Count -eq 0)
$pid15 = Read-Pid $d15
if (Test-Tcp $p15) { Stop-Mock $pid15 }

Write-Host "== case 16: w08 path argument is a number -> FAIL (fix #3) =="
$p16 = $portBase + 16
$r = Invoke-Trace @{
    MOCK_MODE = "w08-path-number"; MOCK_INFO = (Join-Path $tmp "info16.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o16"), "-Port", "$p16", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d16 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o16") -Directory)[0].FullName
$m16 = @(Get-Content -LiteralPath (Join-Path $d16 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
$w16 = @($m16 | Where-Object { $_.workload -eq "w08-tool-calling" })[0]
Check "w08 NOT completed (numeric path fails)" (-not $w16.completed)
Check "reason records the non-string path" ($w16.reason -match "not a string")
$pid16 = Read-Pid $d16
if (Test-Tcp $p16) { Stop-Mock $pid16 }

Write-Host "== case 17: w08 arguments {} with no path member -> FAIL (fix #3) =="
$p17 = $portBase + 17
$r = Invoke-Trace @{
    MOCK_MODE = "w08-path-emptyobj"; MOCK_INFO = (Join-Path $tmp "info17.txt")
} @("-Model", $model, "-Basalt", $stub, "-OutRoot", (Join-Path $tmp "o17"), "-Port", "$p17", "-SaveWaitSec", "5")
Check-Out "exit code 1" ($r.code -eq 1) $r
$d17 = @(Get-ChildItem -LiteralPath (Join-Path $tmp "o17") -Directory)[0].FullName
$m17 = @(Get-Content -LiteralPath (Join-Path $d17 "manifest.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
$w17 = @($m17 | Where-Object { $_.workload -eq "w08-tool-calling" })[0]
Check "w08 NOT completed (missing path fails)" (-not $w17.completed)
Check "reason records the missing path member" ($w17.reason -match "no 'path' member")
$pid17 = Read-Pid $d17
if (Test-Tcp $p17) { Stop-Mock $pid17 }

# stop every server this test started (read pids BEFORE deleting their directories)
Get-ChildItem -LiteralPath $tmp -Directory -ErrorAction SilentlyContinue | ForEach-Object {
    Get-ChildItem -LiteralPath $_.FullName -Filter "server.pid.txt" -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
        $txt = Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue
        if ($txt -match 'server pid:\s*(\d+)') { Stop-Mock ([int]$Matches[1]) }
    }
}
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
Write-Host ""
Write-Host "test-trace: $pass passed, $fail failed"
if ($fail -gt 0) { exit 1 } else { exit 0 }
