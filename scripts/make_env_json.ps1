param(
    [string]$EnvPath = "",
    [string]$OutPath = (Join-Path (Split-Path -Parent $PSScriptRoot) "app\env.json")
)

$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($EnvPath)) {
    $Candidates = @(
        (Join-Path $RootDir ".env"),
        (Join-Path $RootDir "app\.env")
    )
    foreach ($c in $Candidates) {
        if (Test-Path $c) {
            $EnvPath = $c
            break
        }
    }
}

$keys = @(
    "GEMINI_API_KEY",
    "GEMINI_MODEL",
    "ELEVENLABS_API_KEY",
    "GMAIL_ADDRESS",
    "GMAIL_APP_PASSWORD",
    "CALENDAR_ICAL_URL",
    "GOOGLE_WEB_CLIENT_ID"
)

$map = @{}
foreach ($k in $keys) {
    $map[$k] = ""
}

if (-not [string]::IsNullOrWhiteSpace($EnvPath) -and (Test-Path $EnvPath)) {
    Get-Content -Path $EnvPath -Encoding UTF8 | ForEach-Object {
        $line = $_.Trim()
        if ($line -eq "" -or $line.StartsWith("#")) { return }
        $idx = $line.IndexOf("=")
        if ($idx -lt 1) { return }
        $k = $line.Substring(0, $idx).Trim()
        if ($map.ContainsKey($k)) {
            $v = $line.Substring($idx + 1).Trim()
            if (($v.StartsWith('"') -and $v.EndsWith('"')) -or ($v.StartsWith("'") -and $v.EndsWith("'"))) {
                if ($v.Length -ge 2) {
                    $v = $v.Substring(1, $v.Length - 2)
                }
            }
            $map[$k] = $v
        }
    }
}

if ([string]::IsNullOrWhiteSpace($map["GEMINI_MODEL"])) {
    $map["GEMINI_MODEL"] = "gemini-3.1-flash-lite"
}

$json = $map | ConvertTo-Json -Depth 2
$outDir = Split-Path -Parent $OutPath
if (-not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}
[System.IO.File]::WriteAllText($OutPath, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))

Write-Host "Generated $OutPath with $($map.Keys.Count) keys (values kept private)." -ForegroundColor Green
