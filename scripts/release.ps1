param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [string]$Notes = "Release $Version",
    [switch]$DryRun,
    [switch]$SkipUpload
)

$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
$FrontendDir = Join-Path $RootDir "frontend"
$PubspecPath = Join-Path $FrontendDir "pubspec.yaml"
$MakeEnvScript = Join-Path $PSScriptRoot "make_env_json.ps1"

# 1. Normalize version (e.g. 2.0.4 or v2.0.4 -> 2.0.4, build 204)
$CleanVer = $Version.Trim().TrimStart("v", "V")
$Parts = $CleanVer.Split(".")
if ($Parts.Length -lt 3) {
    throw "Version must be semantic X.Y.Z (e.g. 2.0.4)"
}
$BuildNum = ([int]$Parts[0] * 100) + ([int]$Parts[1] * 10) + [int]$Parts[2]
$FullPubspecVersion = "${CleanVer}+${BuildNum}"
$TagName = "v$CleanVer"
$VersionApkName = "IkyBot-$CleanVer-arm64.apk"
$VersionApkPath = Join-Path $RootDir $VersionApkName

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

# 5. Keep only one versioned APK in root: IkyBot-<version>-arm64.apk
Get-ChildItem -Path $RootDir -Filter "*.apk" | Remove-Item -Force
Copy-Item -Path $Arm64Apk -Destination $VersionApkPath -Force
$Sha256 = (Get-FileHash -Path $VersionApkPath -Algorithm SHA256).Hash.ToUpperInvariant()
$ApkMb = [Math]::Round($ApkBytes / 1MB, 2)
Write-Host "==> Built $VersionApkName ($ApkMb MB) | SHA-256: $Sha256"

if ($DryRun) {
    Write-Host "==> DryRun enabled: skipping git tag / optional GitHub upload"
    exit 0
}

# 6. Optional GitHub Release upload via gh CLI (manual GitHub website upload is always supported)
if ($SkipUpload) {
    Write-Host "==> -SkipUpload set. Upload $VersionApkName manually on GitHub: Releases -> Draft a new release -> attach APK -> Publish."
    exit 0
}

$GhCmd = Get-Command gh -ErrorAction SilentlyContinue
if (-not $GhCmd) {
    Write-Host "==> Optional: GitHub CLI (gh) not installed — skipping upload."
    Write-Host "==> Upload $VersionApkName manually on GitHub: Releases -> Draft a new release -> attach $VersionApkName -> Publish."
    exit 0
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

$ReleaseUrl = gh release create $TagName "$VersionApkPath" --title "Iky $TagName" --notes $ReleaseBody
Write-Host "==> Published release: $ReleaseUrl"
