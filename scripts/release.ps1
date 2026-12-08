param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [string]$Notes = "",
    [switch]$DryRun,
    [switch]$SkipCommit,
    [switch]$SkipPush,
    [switch]$SkipUpload
)

$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
$AppDir = Join-Path $RootDir "app"
$PubspecPath = Join-Path $AppDir "pubspec.yaml"
$ChangelogPath = Join-Path $RootDir "CHANGELOG.md"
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
$Today = (Get-Date).ToString("yyyy-MM-dd")

Write-Host "==> Preparing Iky release $TagName ($FullPubspecVersion)"

# 2. Bump version in app/pubspec.yaml cleanly
$PubspecContent = Get-Content -Path $PubspecPath -Raw -Encoding UTF8
$UpdatedPubspec = $PubspecContent -replace "(?m)^version:\s*.*$", "version: $FullPubspecVersion"
if (-not $DryRun) {
    [System.IO.File]::WriteAllText($PubspecPath, $UpdatedPubspec, (New-Object System.Text.UTF8Encoding($false)))
}

# 3. Update CHANGELOG.md if this version heading does not already exist
if ((Test-Path $ChangelogPath) -and (-not $DryRun)) {
    $ChContent = Get-Content -Path $ChangelogPath -Raw -Encoding UTF8
    if ($ChContent -notmatch [regex]::Escape("## [$CleanVer]")) {
        $NoteLine = if ([string]::IsNullOrWhiteSpace($Notes)) { "- Release $CleanVer." } else { "- $Notes" }
        $Entry = "## [$CleanVer] - $Today`n`n$NoteLine`n"
        if ($ChContent -match "## \[Unreleased\]") {
            $ChContent = $ChContent -replace "(?m)(## \[Unreleased\]\r?\n(?:\s*\r?\n)?)", "`$1$Entry`n"
        } else {
            $ChContent = $ChContent.TrimEnd() + "`n`n$Entry"
        }
        [System.IO.File]::WriteAllText($ChangelogPath, $ChContent, (New-Object System.Text.UTF8Encoding($false)))
    }
}

# 4. Generate app/env.json from .env (falling back cleanly to env.example.json if absent)
$RootEnv = Join-Path $RootDir ".env"
$AppEnv = Join-Path $AppDir ".env"
$AppEnvJson = Join-Path $AppDir "env.json"
$ExampleEnvJson = Join-Path $AppDir "env.example.json"
if ((Test-Path $RootEnv) -or (Test-Path $AppEnv)) {
    & $MakeEnvScript
} elseif (-not (Test-Path $AppEnvJson) -and (Test-Path $ExampleEnvJson)) {
    Copy-Item -Path $ExampleEnvJson -Destination $AppEnvJson -Force
}

# 5. Run static analysis, unit/widget tests, and signed split-per-abi release build
Push-Location $AppDir
try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed" }

    flutter analyze --no-fatal-infos
    if ($LASTEXITCODE -ne 0) { throw "flutter analyze failed" }

    flutter test --reporter expanded
    if ($LASTEXITCODE -ne 0) { throw "flutter test failed" }

    $DartDefineArgs = @()
    if (Test-Path $AppEnvJson) {
        $DartDefineArgs += "--dart-define-from-file=env.json"
    }
    flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/app/outputs/symbols @DartDefineArgs
    if ($LASTEXITCODE -ne 0) { throw "flutter build apk failed" }
} finally {
    Pop-Location
}

$Arm64Apk = Join-Path $AppDir "build\app\outputs\flutter-apk\app-arm64-v8a-release.apk"
if (-not (Test-Path $Arm64Apk)) {
    throw "Expected arm64 release APK not found at $Arm64Apk"
}

$ApkBytes = (Get-Item $Arm64Apk).Length
if ($ApkBytes -gt 31457280) {
    throw "APK exceeds 30 MB budget ($ApkBytes bytes)"
}

# 6. Keep only one versioned APK in root: IkyBot-<version>-arm64.apk
Get-ChildItem -Path $RootDir -Filter "*.apk" | Remove-Item -Force
Copy-Item -Path $Arm64Apk -Destination $VersionApkPath -Force
$Sha256 = (Get-FileHash -Path $VersionApkPath -Algorithm SHA256).Hash.ToUpperInvariant()
$ApkMb = [Math]::Round($ApkBytes / 1MB, 2)
Write-Host "==> Built $VersionApkName ($ApkMb MB) | SHA-256: $Sha256"

if ($DryRun) {
    Write-Host "==> DryRun enabled: skipping git commit, tag, push, and optional upload"
    exit 0
}

# 7. Commit version/changelog changes, create release tag, and push
if (-not $SkipCommit) {
    $Changed = git status --porcelain -- app/pubspec.yaml CHANGELOG.md
    if ($Changed) {
        git add app/pubspec.yaml CHANGELOG.md
        git commit -m "chore(release): prepare $TagName"
        if ($LASTEXITCODE -ne 0) { throw "git commit failed" }
    }
    $TagExists = git tag -l $TagName
    if (-not $TagExists) {
        git tag -a $TagName -m "Release $TagName"
        if ($LASTEXITCODE -ne 0) { throw "git tag failed" }
    }
    if (-not $SkipPush) {
        git push origin HEAD
        if ($LASTEXITCODE -ne 0) { throw "git push HEAD failed" }
        git push origin $TagName
        if ($LASTEXITCODE -ne 0) { throw "git push $TagName failed" }
    }
}

# 8. Optional GitHub Release upload via gh CLI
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

$SummaryNotes = if ([string]::IsNullOrWhiteSpace($Notes)) { "Release $TagName" } else { $Notes }
$ReleaseBody = @"
$SummaryNotes

SHA-256: ``$Sha256``
Size: ${ApkMb} MB (arm64-v8a)
"@

$ReleaseUrl = gh release create $TagName "$VersionApkPath" --title "Iky $TagName" --notes $ReleaseBody
Write-Host "==> Published release: $ReleaseUrl"
