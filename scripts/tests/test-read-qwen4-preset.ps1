# test-read-qwen4-preset.ps1 - dependency-free tests for scripts/read-qwen4-preset.ps1
#
# Runs the REAL helper as a SEPARATE PROCESS and captures stdout, stderr and the
# exit code separately. No Pester, no third-party modules, ASCII-only source
# (readable by Windows PowerShell 5.1 without a BOM).
#
# From the repository root:
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\tests\test-read-qwen4-preset.ps1
#   pwsh.exe -NoProfile -File .\scripts\tests\test-read-qwen4-preset.ps1
#
# Exit 0 = all passed, 1 = at least one failure.
# On failure the temp directory is KEPT and its path is printed; on success it
# is removed.
$ErrorActionPreference = 'Stop'

$helper = Join-Path (Split-Path -Parent $PSScriptRoot) 'read-qwen4-preset.ps1'
$hostExe = (Get-Process -Id $PID).Path
$script:Pass = 0
$script:Fail = 0

function Ok([string]$m) { $script:Pass++; Write-Host "  PASS: $m" }
function Bad([string]$m) { $script:Fail++; Write-Host "  FAIL: $m" }

# Spawn the helper as its own process; stdout, stderr and exit code are
# captured separately (no stream mixing, no inherited handles).
function Invoke-Helper([string]$JsonPath) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $hostExe
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $helper + '" "' + $JsonPath + '"'
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $so = $p.StandardOutput.ReadToEnd()
    $se = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    return @{ Out = $so; Err = $se; Code = $p.ExitCode }
}

function Write-Json([string]$Path, $Object) {
    $json = $Object | ConvertTo-Json -Depth 8
    [IO.File]::WriteAllText($Path, $json, (New-Object Text.UTF8Encoding($false)))
}

# A normal preset object with all 8 required fields (+ alias as an extra).
function New-PresetObject([string]$ModelPath) {
    return [ordered]@{
        version = 2
        models  = @([ordered]@{
            model        = $ModelPath
            alias        = 'qwen4-5070'
            gpu          = '0'
            kv           = 'int8'
            'max-context' = 4096
            drafter      = 'off'
            spec         = 0
            'ple-io'     = 'ram'
            'max-running' = 1
        })
    }
}

# Success contract: exit 0, exactly one stdout line, exactly 8 '|'-separated
# fields (7 separators), empty stderr. Returns the field array or $null.
function Assert-SuccessContract($r, [string]$label) {
    if ($r.Code -ne 0) {
        Bad("$label : exit code $($r.Code), expected 0 (stderr: $($r.Err.Trim()))")
        return $null
    }
    if ($r.Err -ne '') {
        Bad("$label : stderr not empty on success: $($r.Err.Trim())")
        return $null
    }
    $lines = @($r.Out -split "`r?`n" | Where-Object { $_ -ne '' })
    if ($lines.Count -ne 1) {
        Bad("$label : stdout has $($lines.Count) non-empty lines, expected exactly 1 (raw: [$($r.Out)])")
        return $null
    }
    $f = $lines[0].Split('|')
    if ($f.Count -ne 8) {
        Bad("$label : field count $($f.Count), expected 8 (line: [$($lines[0])])")
        return $null
    }
    if ($lines[0].Contains('preset read failed')) {
        Bad("$label : diagnostic text leaked into stdout")
        return $null
    }
    Ok("$label : exit 0, one line, 8 fields, clean stderr")
    return ,$f
}

function Assert-Failure($r, [string]$label, [string]$errMustContain) {
    if ($r.Code -ne 1) {
        Bad("$label : exit code $($r.Code), expected 1")
        return
    }
    if ($r.Out -ne '') {
        Bad("$label : stdout not empty on failure: [$($r.Out)]")
        return
    }
    if ($r.Err.Trim() -eq '') {
        Bad("$label : stderr empty, expected a reason")
        return
    }
    if (-not $r.Err.Contains($errMustContain)) {
        Bad("$label : stderr lacks '$errMustContain': $($r.Err.Trim())")
        return
    }
    Ok("$label : exit 1, empty stdout, reason in stderr ($errMustContain)")
}

if (-not (Test-Path -LiteralPath $helper -PathType Leaf)) {
    Write-Host "FAIL: helper not found: $helper"
    exit 1
}

$root = Join-Path ([IO.Path]::GetTempPath()) ('preset-test-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $root | Out-Null

try {
    # --- 1) normal correct preset -> exit 0 --------------------------------
    Write-Host 'case 1: normal correct preset'
    $p1 = Join-Path $root 'normal.json'
    Write-Json $p1 (New-PresetObject '../models/Swift.basalt')
    $r = Invoke-Helper $p1
    $f = Assert-SuccessContract $r 'case 1'
    if ($null -ne $f) {
        if ($f[2] -ceq 'int8' -and $f[3] -ceq '4096' -and $f[7] -ceq '1') {
            Ok('case 1 : field values kv=4096-context/max-running correct')
        } else {
            Bad("case 1 : unexpected field values: $($f -join '|')")
        }
    }

    # --- 2) // at line start and after a JSON value -> both stripped ------
    Write-Host 'case 2: full-line and trailing // comments are stripped'
    $p2 = Join-Path $root 'comments.json'
    $text2 = @"
{
  // full-line comment with "quotes" and // inside it
  "version": 2,
  "models": [
    {
      "model": "../models/Swift.basalt",
      "gpu": "0", // trailing comment after a value
      "kv": "int8",
      "max-context": 4096,
      "drafter": "off",
      "spec": 0,
      "ple-io": "ram",
      "max-running": 1
    }
  ]
}
"@
    [IO.File]::WriteAllText($p2, $text2, (New-Object Text.UTF8Encoding($false)))
    $r = Invoke-Helper $p2
    $f = Assert-SuccessContract $r 'case 2'
    if ($null -ne $f) {
        if ($f[1] -ceq '0' -and $f[0].EndsWith('Swift.basalt')) {
            Ok('case 2 : comments removed, values intact')
        } else {
            Bad("case 2 : unexpected field values: $($f -join '|')")
        }
    }

    # --- 3) // INSIDE a string is preserved --------------------------------
    Write-Host 'case 3: // inside a string value is preserved'
    $p3 = Join-Path $root 'inslash.json'
    $o3 = New-PresetObject '../models/Swift.basalt'
    $o3.models[0].kv = 'in//ternal'
    Write-Json $p3 $o3
    $r = Invoke-Helper $p3
    $f = Assert-SuccessContract $r 'case 3'
    if ($null -ne $f) {
        if ($f[2] -ceq 'in//ternal') {
            Ok('case 3 : kv round-tripped as in//ternal')
        } else {
            Bad("case 3 : kv is [$($f[2])], expected [in//ternal]")
        }
    }

    # --- 4) https:// inside a string is preserved ---------------------------
    Write-Host 'case 4: https:// inside a string value is preserved'
    $p4 = Join-Path $root 'url.json'
    $o4 = New-PresetObject '../models/Swift.basalt'
    $o4.models[0].drafter = 'https://example.com/dflash'
    Write-Json $p4 $o4
    $r = Invoke-Helper $p4
    $f = Assert-SuccessContract $r 'case 4'
    if ($null -ne $f) {
        if ($f[4] -ceq 'https://example.com/dflash') {
            Ok('case 4 : https:// round-tripped intact')
        } else {
            Bad("case 4 : drafter is [$($f[4])], expected [https://example.com/dflash]")
        }
    }

    # --- 5) escaped quote does not end the string (and // after it stays in-string) ---
    Write-Host 'case 5: escaped quote does not end the string'
    $p5 = Join-Path $root 'escquote.json'
    $o5 = New-PresetObject '../models/Swift.basalt'
    $specVal = 'a' + [char]34 + 'b // still inside the string'
    $o5.models[0].spec = $specVal
    Write-Json $p5 $o5
    $r = Invoke-Helper $p5
    $f = Assert-SuccessContract $r 'case 5'
    if ($null -ne $f) {
        if ($f[5] -ceq $specVal) {
            Ok('case 5 : escaped quote kept the string open, trailing // preserved')
        } else {
            Bad("case 5 : spec is [$($f[5])], expected [$specVal]")
        }
    }

    # --- 6) sequences of 1..4 backslashes before quotes (JSON from ConvertTo-Json)
    Write-Host 'case 6: backslash sequences of length 1..4 before quotes'
    $BS = [char]92    # backslash built from a char code: unambiguous in this source
    $DQ = [char]34    # double quote
    $backslashCases = @(
        [pscustomobject]@{ N = 1; V = 'A' + $DQ + 'B' }   # JSON: A then escaped quote then B
        [pscustomobject]@{ N = 2; V = 'A' + $BS }         # JSON: A then 2 backslashes, then close
        [pscustomobject]@{ N = 3; V = 'A' + $BS + $DQ }   # JSON: A then 3 backslashes then quote
        [pscustomobject]@{ N = 4; V = 'A' + $BS + $BS }   # JSON: A then 4 backslashes, then close
    )
    foreach ($case in $backslashCases) {
        $n = $case.N
        $v = $case.V
        $p6 = Join-Path $root ("bs$n.json")
        $o6 = New-PresetObject '../models/Swift.basalt'
        $o6.models[0].gpu = $v
        Write-Json $p6 $o6
        $r = Invoke-Helper $p6
        $f = Assert-SuccessContract $r "case 6.$n"
        if ($null -ne $f) {
            if ($f[1] -ceq $v) {
                Ok("case 6.$n : value [$v] round-tripped exactly")
            } else {
                Bad("case 6.$n : gpu is [$($f[1])], expected [$v]")
            }
        }
    }

    # --- 7) model path with spaces + relative resolution -------------------
    Write-Host 'case 7: spaces in paths and relative model resolution'
    $dirP = Join-Path $root 'dir with spaces'
    $preDir = Join-Path $dirP 'presets'
    New-Item -ItemType Directory -Path $preDir | Out-Null
    $p7 = Join-Path $preDir 'my preset.json'
    Write-Json $p7 (New-PresetObject '../models/Space Model.basalt')
    $r = Invoke-Helper $p7
    $f = Assert-SuccessContract $r 'case 7'
    if ($null -ne $f) {
        $expected = [IO.Path]::GetFullPath((Join-Path $preDir '../models/Space Model.basalt'))
        if ($f[0] -ceq $expected -and $f[0].Contains('Space Model.basalt') -and $f[0].Contains(' ')) {
            Ok("case 7 : model resolved relative to preset dir: $expected")
        } else {
            Bad("case 7 : model is [$($f[0])], expected [$expected]")
        }
    }

    # --- 8) failure modes: invalid JSON / missing file / missing field -----
    Write-Host 'case 8: failure modes'
    $p8a = Join-Path $root 'bad.json'
    [IO.File]::WriteAllText($p8a, '{ "models": [ { "model": "x" ', (New-Object Text.UTF8Encoding($false)))
    Assert-Failure (Invoke-Helper $p8a) 'case 8.a invalid JSON' 'JSON parse error'

    $p8b = Join-Path $root 'no-such-preset.json'
    Assert-Failure (Invoke-Helper $p8b) 'case 8.b missing preset' 'preset file not found'

    $p8c = Join-Path $root 'missing-field.json'
    $o8 = New-PresetObject '../models/Swift.basalt'
    $o8.models[0].Remove('kv')
    Write-Json $p8c $o8
    Assert-Failure (Invoke-Helper $p8c) 'case 8.c missing kv' 'models[0].kv is missing'
} catch {
    Bad("unexpected exception: $($_.Exception.Message)")
}

Write-Host ''
Write-Host ('test-read-qwen4-preset: {0} passed, {1} failed' -f $script:Pass, $script:Fail)
if ($script:Fail -gt 0) {
    Write-Host "TEMP DIRECTORY KEPT for diagnostics: $root"
    exit 1
}
Remove-Item -Recurse -Force $root
exit 0
