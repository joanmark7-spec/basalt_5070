# read-qwen4-preset.ps1 - machine-readable preset reader for bench-5070.bat.
#
# Contract (called as: powershell -NoProfile -File read-qwen4-preset.ps1 "<preset>"):
#   stdout : EXACTLY one line, the8 fields joined with '|':
#            model(full path)|gpu|kv|max-context|drafter|spec|ple-io|max-running
#            spaces are preserved inside a field (the bat splits on '|' only);
#   stderr : human-readable diagnostics ONLY (the real failure reason);
#   exit   : 0 on success, 1 on any failure.
# Nothing else is ever written to stdout, so the bat's FOR /F parse stays clean.
#
# Compatible with Windows PowerShell 5.1 and PowerShell 7+ (no PS7-only syntax).
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$PresetPath
)

$ErrorActionPreference = 'Stop'

function Fail([string]$Reason) {
    [Console]::Error.WriteLine("preset read failed: {0}" -f $Reason)
    exit 1
}

try {
    if (-not (Test-Path -LiteralPath $PresetPath -PathType Leaf)) {
        Fail ("preset file not found: " + $PresetPath)
    }
    $full = (Resolve-Path -LiteralPath $PresetPath).Path
    $text = [IO.File]::ReadAllText($full, [Text.Encoding]::UTF8)

    # Strip // comments OUTSIDE string literals - same rule as serve/util/config_json.py
    # (comment text is blanked with spaces; "https://..." inside a JSON string is kept).
    $sb = New-Object System.Text.StringBuilder
    $quoted = $false
    $start = 0
    $i = 0
    while ($i -lt $text.Length) {
        $ch = $text[$i]
        if ($ch -eq [char]34) {
            $quoted = -not $quoted
        } elseif ((-not $quoted) -and ($ch -eq '/') -and (($i + 1) -lt $text.Length) -and ($text[$i + 1] -eq '/')) {
            $nl = $text.IndexOf([char]10, $i)
            if ($nl -lt 0) { $nl = $text.Length }
            [void]$sb.Append($text.Substring($start, $i - $start))
            [void]$sb.Append((' ' * ($nl - $i)))
            $start = $i = $nl
            continue
        }
        $i++
    }
    [void]$sb.Append($text.Substring($start))
    $clean = $sb.ToString()

    try {
        $j = $clean | ConvertFrom-Json
    } catch {
        Fail ("JSON parse error in " + $full + ": " + $_.Exception.Message)
    }
    if ($null -eq $j) {
        Fail ("empty JSON document in " + $full)
    }
    if ($null -eq $j.models) {
        Fail ("no models array in " + $full)
    }
    $models = @($j.models)
    if ($models.Count -lt 1) {
        Fail ("models array is empty in " + $full)
    }
    $m = $models[0]
    if ($null -eq $m) {
        Fail ("models[0] is null in " + $full)
    }

    $want = @('model', 'gpu', 'kv', 'max-context', 'drafter', 'spec', 'ple-io', 'max-running')
    $vals = @{}
    foreach ($k in $want) {
        $prop = $m.PSObject.Properties[$k]
        if ($null -eq $prop) {
            Fail ("models[0]." + $k + " is missing in " + $full)
        }
        $v = [string]$prop.Value
        if ($v -eq '') {
            Fail ("models[0]." + $k + " is empty in " + $full)
        }
        $vals[$k] = $v
    }

    # Model path is resolved RELATIVE TO THE PRESET'S DIRECTORY (serve/config.py
    # config_dir() semantics), e.g. "../models/X.basalt" -> <preset dir>/../models/X.basalt.
    $presetDir = Split-Path -Parent $full
    $modelPath = [IO.Path]::GetFullPath((Join-Path $presetDir $vals['model']))

    $fields = @($modelPath,
                $vals['gpu'], $vals['kv'], $vals['max-context'],
                $vals['drafter'], $vals['spec'], $vals['ple-io'], $vals['max-running'])
    foreach ($f in $fields) {
        if ($f.IndexOf('|') -ge 0) {
            Fail ("field contains '|', cannot be passed through: " + $f)
        }
    }

    [Console]::Out.WriteLine(($fields -join '|'))
    exit 0
} catch {
    Fail ($_.Exception.Message)
}
