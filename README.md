# Iky — Standalone Personal AI Assistant (v2.0.4)

> **Iky** (`com.bhargava.iky`, version `2.0.4+204`) is a 100% standalone Android personal assistant built in Flutter/Dart with zero Python or remote backend dependencies at runtime. Everything runs directly on your device: local SQLite storage (`sqflite` with WAL mode & task audit history), Android Keystore encryption (`flutter_secure_storage`), startup `ListModels`-selected streaming Gemini REST (preserving `thoughtSignature` across multi-turn function calling), **ElevenLabs** curated voices (`Alice`, `Lily`, `Sarah` — defaulting to `Alice`), **Google Sign-In + Gmail REST** (with independent App Password fallback), native Android Calendar (`device_calendar` + Google Calendar REST fallback), 12-hour **AM/PM** formatting everywhere, exact spoken reminders (`android_alarm_manager_plus` + WorkManager safety net), **Light & Dark** themes, and an in-app **Private GitHub Release Self-Updater**.

---

## What's New in v2.0.4

- **Clean Voice Lineup (`Alice`, `Lily`, `Sarah`)**:
  - Removed custom voice entries and locked/paid-plan UI completely; kept only the curated ElevenLabs voices (`Alice`, `Lily`, `Sarah`) with automatic migration to **Alice** for existing installs.
  - Added Android media volume & ringer checks before speaking, showing **"Your phone volume is muted"** when muted or very low.
- **Persistent Google Sign-In & App Password Route (`lib/services/google_auth_service.dart`, `secret_store_service.dart`)**:
  - Restores signed-in sessions silently on startup and in background workers, refreshes expired access tokens cleanly via `clearAuthCache()` + `signInSilently()`, persists connected email metadata safely across app updates, and displays plain-language error messages with **Retry** + **Use app password instead** buttons (while writing diagnostic details only to the hidden 7-tap log).
- **Neutral Self-Updater Copy (`lib/services/app_updater_service.dart`, `settings_screen.dart`)**:
  - Replaced configuration/token/file strings in **Settings → About** with neutral grey text (**"Updates aren't available in this build."** when unconfigured).
- **Reliable Reminder Notifications, Background Actions & Chat Record (`alarm_audio_service.dart`, `AndroidManifest.xml`)**:
  - Formatted reminder notifications with title **"Reminder"**, friendly body (`"<note> — it's time, <name>."`), and working background **`Done`** and **`Snooze 10 min`** actions (`ActionBroadcastReceiver`), tap-to-open **Chat**, automatic `"Reminder: <task> - <note>"` chat history logging in SQLite, WorkManager due-reminder safety-net catch-up, and unrestricted battery guidance.
- **UI & Stability QA Polish**:
  - Updated onboarding/settings optional label to **"Pronunciation (optional)"**, locked portrait orientation, added `PopScope` Android Back handling, fixed the Chat voice-input callback, verified `1.35x` accessibility text scaling without overflow, and passed a 2,000-event `adb monkey` stress pass on the release APK.

---

## Setting Up Google Sign-In (Google Cloud Console)

Because Google Sign-In on Android ties the OAuth Client to the app's package name and signing key:

1. Open **Google Cloud Console → APIs & Services → Enabled APIs** and enable **Gmail API** (and optionally **Google Calendar API**).
2. Under **OAuth consent screen**, add the Gmail/Calendar scopes you use and add your Google account under **Test users** (while the app is in Testing status).
3. Under **Credentials → Create Credentials → OAuth client ID → Android**, enter:
   - **Package name**: `com.bhargava.iky`
   - **SHA-1 certificate fingerprint**: `54:8E:39:55:09:EC:2D:1A:D6:89:69:03:8A:EB:E6:6D:F5:3F:FF:5D`
4. *(Optional)* If you also want a Web Client ID passed via `serverClientId`, create a **Web application** OAuth client ID and set `GOOGLE_WEB_CLIENT_ID=...` in `backend/.env` before running `scripts/make_env_json.ps1`.
5. Without Cloud Console setup, tap **"Use app password instead"** inside Iky to connect Gmail via IMAP/SMTP independently.

---

## Setting Up Private GitHub Self-Updates

1. **Create or link a GitHub Repository** and push this project:
   ```powershell
   git remote add origin https://github.com/<your-username>/<your-private-repo>.git
   git branch -M main
   git push -u origin main
   ```
   *(Verify with `git status` before pushing that `backend/.env`, `frontend/env.json`, `keys/`, `*.jks`, and `*.apk` are excluded by `.gitignore`.)*
2. **Sign in to GitHub CLI** (used by `scripts\release.ps1` to publish releases):
   ```powershell
   winget install GitHub.cli
   gh auth login
   ```
3. **Create a Fine-Grained Read-Only PAT** on GitHub (for the app's in-app updater):
   - Go to **GitHub Settings → Developer settings → Personal access tokens → Fine-grained tokens**.
   - Restrict it **only** to your `Iky-Bot` repository and grant **Contents: Read-only** (no write access).
   - Add two lines to `backend\.env` (gitignored):
     ```env
     GITHUB_REPO=your-username/Iky-Bot
     GITHUB_TOKEN=github_pat_...
     ```
   - Regenerate build defines with `.\scripts\make_env_json.ps1` before building.
4. **Ship a New Release in One Command**:
   ```powershell
   .\scripts\release.ps1 -Version 2.0.5 -Notes "What changed in v2.0.5"
   ```
   Your installed APK checks once daily automatically (or on demand via **Settings → About → Check for updates**), downloads the `arm64-v8a` APK with SHA-256 verification, and opens Android's package installer.

---

## Deliverable & Build Details

- **Package Name**: `com.bhargava.iky`
- **Version**: `2.0.4+204`
- **Single Standalone APK**: **`IkyBot.apk`** (`arm64-v8a`, `21.72 MB`, signed with `keys/iky-release.jks`)
- **Release Signing SHA-1**: `54:8E:39:55:09:EC:2D:1A:D6:89:69:03:8A:EB:E6:6D:F5:3F:FF:5D`

### Install on Your Phone

Transfer **`IkyBot.apk`** to your Android phone and tap to install, or via USB Debugging:

```powershell
adb install -r IkyBot.apk
```
