param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [string]$Notes = "Release $Version",
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
$FrontendDir = Join-Path $RootDir "frontend"
$PubspecPath = Join-Path $FrontendDir "pubspec.yaml"
$MakeEnvScript = Join-Path $PSScriptRoot "make_env_json.ps1"
$RootApkPath = Join-Path $RootDir "IkyBot.apk"

# 1. Normalize version (e.g. 2.0.4 or v2.0.4 -> 2.0.4, build 204)
$CleanVer = $Version.Trim().TrimStart("v", "V")
$Parts = $CleanVer.Split(".")
if ($Parts.Length -lt 3) {
    throw "Version must be semantic X.Y.Z (e.g. 2.0.4)"
}
$BuildNum = ([int]$Parts[0] * 100) + ([int]$Parts[1] * 10) + [int]$Parts[2]
$FullPubspecVersion = "${CleanVer}+${BuildNum}"
$TagName = "v$CleanVer"

Write-Host "==> Preparing Iky release $TagName ($FullPubspecVersion)"

# 2. Update pubspec.yaml version cleanly
$PubspecContent = Get-Content -Path $PubspecPath -Raw -Encoding UTF8
$UpdatedPubspec = $PubspecContent -replace "(?m)^version:\s*.*$", "version: $FullPubspecVersion"
if (-not $DryRun) {
    Set-Content -Path $PubspecPath -Value $UpdatedPubspec -Encoding UTF8 -NoNewline
}

# 3. Regenerate env.json from backend/.env (never printing values)
& $MakeEnvScript

# 4. Run static analysis, unit/widget tests, and signed split-per-abi release build
Push-Location $FrontendDir
try {
    flutter analyze --no-fatal-infos
    if ($LASTEXITCODE -ne 0) { throw "flutter analyze failed" }

    flutter test --reporter expanded
    if ($LASTEXITCODE -ne 0) { throw "flutter test failed" }

    flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/app/outputs/symbols --dart-define-from-file=env.json
    if ($LASTEXITCODE -ne 0) { throw "flutter build apk failed" }
} finally {
    Pop-Location
}

$Arm64Apk = Join-Path $FrontendDir "build\app\outputs\flutter-apk\app-arm64-v8a-release.apk"
if (-not (Test-Path $Arm64Apk)) {
    throw "Expected arm64 release APK not found at $Arm64Apk"
}

$ApkBytes = (Get-Item $Arm64Apk).Length
if ($ApkBytes -gt 31457280) {
    throw "APK exceeds 30 MB budget ($ApkBytes bytes)"
}

Copy-Item -Path $Arm64Apk -Destination $RootApkPath -Force
$Sha256 = (Get-FileHash -Path $RootApkPath -Algorithm SHA256).Hash.ToLowerInvariant()
$ApkMb = [Math]::Round($ApkBytes / 1MB, 2)
Write-Host "==> Built IkyBot.apk ($ApkMb MB) | SHA-256: $Sha256"

# 5. Clean duplicate APK outputs in root so only IkyBot.apk stays
Get-ChildItem -Path $RootDir -Filter "*.apk" | Where-Object { $_.FullName -ne $RootApkPath } | Remove-Item -Force

# 6. Upload to Private GitHub Releases using gh CLI (never embeds secrets in git)
if ($DryRun) {
    Write-Host "==> DryRun enabled: skipping git commit / tag / gh release create"
    exit 0
}

$GhCmd = Get-Command gh -ErrorAction SilentlyContinue
if (-not $GhCmd) {
    throw "GitHub CLI (gh) is not installed. Install with: winget install GitHub.cli && gh auth login"
}

$ReleaseBody = @"
$Notes

SHA-256: ``$Sha256``
Size: ${ApkMb} MB (arm64-v8a)
"@

$TagExists = git tag -l $TagName
if (-not $TagExists) {
    git add frontend/pubspec.yaml
    git commit -m "Release $TagName"
    git tag $TagName
}

$ReleaseUrl = gh release create $TagName "$Arm64Apk#IkyBot-arm64-v8a-$CleanVer.apk" --title "Iky $TagName" --notes $ReleaseBody
Write-Host "==> Published private release: $ReleaseUrl"
