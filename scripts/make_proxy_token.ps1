param(
    [switch]$Rotate,
    [switch]$PushToWorker,
    [string]$EnvPath = (Join-Path (Split-Path -Parent $PSScriptRoot) ".env"),
    [string]$DevVarsPath = (Join-Path (Split-Path -Parent $PSScriptRoot) "proxy\.dev.vars")
)

$ErrorActionPreference = "Stop"

# Generate 32 cryptographically random bytes encoded as base64url (no padding)
$bytes = New-Object byte[] 32
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
$rng.Dispose()
$token = [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')

# Store into gitignored root .env (replacing or appending PROXY_APP_TOKEN silently)
$envLines = if (Test-Path $EnvPath) { Get-Content -Path $EnvPath -Encoding UTF8 } else { @() }
$updated = @()
$found = $false
foreach ($line in $envLines) {
    if ($line -match '^\s*PROXY_APP_TOKEN\s*=') {
        $updated += "PROXY_APP_TOKEN=$token"
        $found = $true
    } else {
        $updated += $line
    }
}
if (-not $found) {
    $updated += "PROXY_APP_TOKEN=$token"
}
[System.IO.File]::WriteAllText($EnvPath, ($updated -join "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))

# Keep proxy/.dev.vars in sync for local wrangler dev (also gitignored)
$devVarsLines = if (Test-Path $DevVarsPath) { Get-Content -Path $DevVarsPath -Encoding UTF8 } else { @() }
$devOut = @()
$devFound = $false
foreach ($line in $devVarsLines) {
    if ($line -match '^\s*PROXY_APP_TOKEN\s*=') {
        $devOut += "PROXY_APP_TOKEN=$token"
        $devFound = $true
    } else {
        $devOut += $line
    }
}
if (-not $devFound) {
    # Pull GEMINI_API_KEY and ELEVENLABS_API_KEY from .env if present for local dev convenience
    foreach ($line in $updated) {
        if ($line -match '^\s*(GEMINI_API_KEY|ELEVENLABS_API_KEY)\s*=') {
            $devOut += $line.Trim()
        }
    }
    $devOut += "PROXY_APP_TOKEN=$token"
}
[System.IO.File]::WriteAllText($DevVarsPath, ($devOut -join "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))

# Rebuild app/env.json cleanly without printing secrets
& (Join-Path $PSScriptRoot "make_env_json.ps1")

Write-Host "Generated new PROXY_APP_TOKEN and updated .env, proxy/.dev.vars, and app/env.json (token kept private)." -ForegroundColor Green

if ($PushToWorker) {
    $proxyDir = Join-Path (Split-Path -Parent $PSScriptRoot) "proxy"
    Push-Location $proxyDir
    try {
        $token | npx wrangler secret put PROXY_APP_TOKEN
        if ($LASTEXITCODE -ne 0) { throw "wrangler secret put failed" }
        Write-Host "Uploaded PROXY_APP_TOKEN secret to Cloudflare Worker." -ForegroundColor Green
    } finally {
        Pop-Location
    }
} else {
    Write-Host "Next: push the secret to Cloudflare Worker without exposing it in shell history:"
    Write-Host '  .\scripts\make_proxy_token.ps1 -PushToWorker'
}
