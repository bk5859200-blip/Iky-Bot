# Release Process

Iky uses semantic versioning (`X.Y.Z`) paired with an integer Android `versionCode` (`X*100 + Y*10 + Z`, e.g., `2.0.4+204`). Releases are distributed via **GitHub Releases** as signed `arm64-v8a` APKs.

---

## 1. Automated Build, Test & Package

Run `scripts/release.ps1` from the repository root:

```powershell
# Builds, tests, updates pubspec + CHANGELOG, commits, tags, and skips gh upload
.\scripts\release.ps1 -Version 2.0.4 -Notes "Summary of changes" -SkipUpload
```

What the script performs:
1. Bumps `version:` in `app/pubspec.yaml`.
2. Ensures `CHANGELOG.md` has a heading for the target version.
3. Generates `app/env.json` from local `.env` (or falls back to `app/env.example.json` if `.env` is absent).
4. Runs `flutter pub get`, `flutter analyze --no-fatal-infos`, and `flutter test --reporter expanded`.
5. Builds obfuscated split-per-ABI release APKs and copies the signed `arm64-v8a` build (< 30 MB budget) to `IkyBot-<version>-arm64.apk` in the repo root, printing its **SHA-256** checksum.
6. Commits `app/pubspec.yaml` + `CHANGELOG.md`, tags `v<version>`, pushes `HEAD` and the tag (`-SkipCommit` / `-SkipPush` / `-DryRun` available).
7. Optionally uploads via `gh release create` if GitHub CLI is installed and `-SkipUpload` is not passed.

---

## 2. Manual Upload on GitHub Website (No Tokens Needed)

1. Open your repository on GitHub and click **Releases** (right sidebar).
2. Click **Draft a new release**.
3. Under **Choose a tag**, select the pushed tag (e.g., `v2.0.4`) or create it on `main`.
4. Set **Release title** (e.g., `Iky v2.0.4`) and paste release notes + SHA-256 checksum.
5. Drag and drop `IkyBot-<version>-arm64.apk` into the **Attach binaries** dropzone.
6. Click **Publish release**.

Once published, tapping **Settings → About → Check for updates** inside the app opens the latest release page directly in the phone's browser.
