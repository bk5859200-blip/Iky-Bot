# Iky — Standalone Personal AI Assistant (v2.0.3)

> **Iky** (`com.bhargava.iky`, version `2.0.3+203`) is a 100% standalone Android personal assistant built in Flutter/Dart with zero Python or remote backend dependencies at runtime. Everything runs directly on your device: local SQLite storage (`sqflite` with WAL mode & task audit history), Android Keystore encryption (`flutter_secure_storage`), startup `ListModels`-selected streaming Gemini REST (preserving `thoughtSignature` across multi-turn function calling), **ElevenLabs-only** neural voice (`My voice` + `Alice`/`Lily`/`Sarah`), **Google Sign-In + Gmail REST** (with guided App Password fallback), native Android Calendar (`device_calendar` + Google Calendar REST fallback), 12-hour **AM/PM** formatting everywhere, exact spoken alarms (`android_alarm_manager_plus`), **Light & Dark** themes, and an in-app **Private GitHub Release Self-Updater**.

---

## What's New in v2.0.3

- **Zero Hardcoded Personal Data + Proper Profile & Pronunciation Editor (`lib/providers/settings_provider.dart`, `onboarding_screen.dart`, `settings_screen.dart`)**:
  - Removed all hardcoded personal names and text everywhere; fresh onboarding and replayed Welcome Guide start completely empty.
  - Added `1..24`-character Unicode name validation, clear `(x)` button, optional spoken pronunciation field (*"How should I pronounce it?"*), live **Hear it** button, and instant TTS cache invalidation + reminder regeneration on rename.
- **Calendar Permission & Google Calendar REST Fallback (`lib/services/calendar_service.dart`, `AndroidManifest.xml`)**:
  - Added `WRITE_CALENDAR` alongside `READ_CALENDAR`, requested `Permission.calendarFullAccess` + `device_calendar` with loading states, permanent-denial detection -> **Open Settings** dialog + resume auto-refresh, and an alternate **"Use my Google Calendar"** REST API option (`calendar.readonly`).
- **Gemini Email HTTP 400 Root-Cause Fix (`lib/services/gemini_agent_service.dart`)**:
  - Preserved full response `parts` verbatim (`thoughtSignature` + `functionCall.id`) on multi-turn tool calls (`read_unread_emails`, `search_emails`, `summarize_emails`) and omitted/auto-retried `thinkingConfig` on models that reject it (`gemini-3.5-*`).
- **Overnight Task Durability & Completed Section (`lib/services/local_db_service.dart`, `alarm_audio_service.dart`, `tasks_screen.dart`)**:
  - Enabled SQLite WAL mode + `busy_timeout`, added `task_audit_log` tracking every mutation (`caller`, `reason`), and moved fired one-time spoken reminders to the **Completed** filter tab instead of losing or deleting them.
- **In-App Private GitHub Release Updater (`lib/services/app_updater_service.dart`, `scripts/release.ps1`)**:
  - Silent daily check + manual **Check for updates** in **Settings → About**, with streaming download progress bar, byte-size + SHA-256 verification, and Android `FileProvider` install trigger (`REQUEST_INSTALL_PACKAGES`).

---

## Setting Up Private GitHub Self-Updates

1. **Create a Private GitHub Repository** and push this project:
   ```powershell
   git remote add origin https://github.com/<your-username>/<your-private-repo>.git
   git branch -M main
   git push -u origin main
   ```
   *(Verify with `git status` before pushing that `backend/.env`, `frontend/env.json`, `keys/`, `*.jks`, and `*.apk` are excluded by `.gitignore`.)*
2. **Sign in to GitHub CLI** (used by `scripts\release.ps1` to publish private releases):
   ```powershell
   winget install GitHub.cli
   gh auth login
   ```
3. **Create a Fine-Grained Read-Only PAT** on GitHub (for the app's in-app updater):
   - Go to **GitHub Settings → Developer settings → Personal access tokens → Fine-grained tokens**.
   - Restrict it **only** to your private `iky-bot` repository.
   - Under **Repository permissions**, grant **Contents: Read-only** (no write access).
   - Add two lines to `backend\.env` (gitignored):
     ```env
     GITHUB_REPO=your-username/your-private-repo
     GITHUB_TOKEN=github_pat_...
     ```
4. **Ship a New Release in One Command**:
   ```powershell
   .\scripts\release.ps1 -Version 2.0.4 -Notes "What changed in v2.0.4"
   ```
   Your installed APK will detect the new private release automatically within 24 hours (or immediately via **Settings → About → Check for updates**), download the `arm64-v8a` APK with SHA-256 verification, and open Android's package installer.

---

## Deliverable & Build Details

- **Package Name**: `com.bhargava.iky`
- **Version**: `2.0.3+203`
- **Single Standalone APK**: **`IkyBot.apk`** (`arm64-v8a`, under 30 MB, signed with `keys/iky-release.jks`)
- **Release Signing SHA-1**: `54:8E:39:55:09:EC:2D:1A:D6:89:69:03:8A:EB:E6:6D:F5:3F:FF:5D`

### Install on Your Phone

Transfer **`IkyBot.apk`** to your Android phone and tap to install, or via USB Debugging:

```powershell
adb install -r IkyBot.apk
```
