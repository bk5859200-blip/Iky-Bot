$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
$HookSrc = Join-Path $PSScriptRoot "hooks\pre-commit"
$HooksDir = Join-Path $RootDir ".git\hooks"
$HookDst = Join-Path $HooksDir "pre-commit"

if (-not (Test-Path $HookSrc)) {
    throw "Source hook not found at $HookSrc"
}
if (-not (Test-Path $HooksDir)) {
    New-Item -ItemType Directory -Path $HooksDir -Force | Out-Null
}

# Normalize LF so Windows Git Bash / sh executes cleanly
$Content = (Get-Content -Path $HookSrc -Raw -Encoding UTF8) -replace "`r`n", "`n"
[System.IO.File]::WriteAllText($HookDst, $Content, (New-Object System.Text.UTF8Encoding($false)))

# Track executable bit in git for scripts/hooks/pre-commit
git -C $RootDir update-index --add --chmod=+x "scripts/hooks/pre-commit" 2>$null | Out-Null

Write-Host "Installed git pre-commit hook -> $HookDst" -ForegroundColor Green
if (-not (Get-Command gitleaks -ErrorAction SilentlyContinue)) {
    Write-Host "Note: gitleaks binary not found in PATH; install with 'winget install Gitleaks.Gitleaks' (built-in regex guard active as fallback)." -ForegroundColor Yellow
}
