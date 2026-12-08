# Iky — Standalone Personal AI Assistant (v2.0.4)

> **Iky** (`com.bhargava.iky`, version `2.0.4+204`) is a 100% standalone Android personal assistant built in Flutter/Dart with zero Python or remote backend dependencies at runtime. Everything runs directly on your device: local SQLite storage (`sqflite` with WAL mode & task audit history), Android Keystore encryption (`flutter_secure_storage`), startup `ListModels`-selected streaming Gemini REST (preserving `thoughtSignature` across multi-turn function calling), **ElevenLabs** curated voices (`Alice`, `Lily`, `Sarah` — defaulting to `Alice`), **Google Sign-In + Gmail REST** (with independent App Password fallback), native Android Calendar (`device_calendar` + Google Calendar REST fallback), 12-hour **AM/PM** formatting everywhere, exact spoken reminders (`android_alarm_manager_plus` + WorkManager safety net), **Light & Dark** themes, and a token-free **Check for updates** link in Settings.

---

## What's New in v2.0.4

- **Clean Voice Lineup (`Alice`, `Lily`, `Sarah`)**:
  - Removed custom voice entries and locked/paid-plan UI completely; kept only curated ElevenLabs voices (`Alice`, `Lily`, `Sarah`) with automatic migration to **Alice** for existing installs.
  - Added Android media volume & ringer checks before speaking, showing **"Your phone volume is muted"** when muted or very low.
- **Persistent Google Sign-In & App Password Route (`lib/services/google_auth_service.dart`, `secret_store_service.dart`)**:
  - Restores signed-in sessions silently on startup and in background workers, refreshes expired access tokens cleanly via `clearAuthCache()` + `signInSilently()`, persists connected email metadata safely across app updates, and displays plain-language error messages with **Retry** + **Use app password instead** buttons (while writing diagnostic details only to the hidden 7-tap log).
- **Simple, Token-Free Updates (`Settings → About`)**:
  - Removed all GitHub API tokens, in-app APK downloading, `REQUEST_INSTALL_PACKAGES`, and `FileProvider`.
  - Tapping **Check for updates** opens the public GitHub Releases page (`https://github.com/bk5859200-blip/Iky-Bot/releases/latest`) in your phone's browser with clear guidance: *"Download the newest IkyBot APK there, then tap it to install."*
- **Reliable Reminder Notifications, Background Actions & Chat Record (`alarm_audio_service.dart`, `AndroidManifest.xml`)**:
  - Formatted reminder notifications with title **"Reminder"**, friendly body (`"<note> — it's time, <name>."`), working background **`Done`** and **`Snooze 10 min`** actions (`ActionBroadcastReceiver`), tap-to-open **Chat**, automatic `"Reminder: <task> - <note>"` chat history logging in SQLite, WorkManager due-reminder safety-net catch-up, and unrestricted battery guidance.
- **UI & Stability QA Polish**:
  - Updated onboarding/settings optional label to **"Pronunciation (optional)"**, locked portrait orientation, added `PopScope` Android Back handling, fixed the Chat voice-input callback, verified `1.35x` accessibility text scaling without overflow, and passed a 2,000-event `adb monkey` stress pass on the release APK.

---

## Building & Uploading a Release Manually (No Tokens Needed)

1. **Build the signed arm64 APK** (runs analyzer, tests, split-per-abi release build, and outputs **`IkyBot-<version>-arm64.apk`** in the project root):
   ```powershell
   .\scripts\release.ps1 -Version 2.0.4 -SkipUpload
   ```
   *(If GitHub CLI `gh` is installed and you omit `-SkipUpload`, `scripts\release.ps1` will optionally create the release for you; if `gh` is not installed, it skips upload cleanly without failing.)*
2. **Upload manually on GitHub**:
   - Open your repository on GitHub → **Releases** → **Draft a new release**.
   - Set **Choose a tag** to e.g. `v2.0.4` (and a release title such as `Iky v2.0.4`).
   - Drag and drop **`IkyBot-<version>-arm64.apk`** into the binaries attachment box.
   - Click **Publish release**.
3. On your phone, open **Settings → About → Check for updates** to jump directly to `releases/latest` in the browser, download the newest APK, and tap it to update.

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

## Deliverable & Build Details

- **Package Name**: `com.bhargava.iky`
- **Version**: `2.0.4+204`
- **Signed Release APK**: **`IkyBot-2.0.4-arm64.apk`** (`arm64-v8a`, under 30 MB, signed with `keys/iky-release.jks`)
- **Release Signing SHA-1**: `54:8E:39:55:09:EC:2D:1A:D6:89:69:03:8A:EB:E6:6D:F5:3F:FF:5D`

### Install on Your Phone

Transfer **`IkyBot-2.0.4-arm64.apk`** to your Android phone and tap to install, or via USB Debugging:

```powershell
adb install -r IkyBot-2.0.4-arm64.apk
```
