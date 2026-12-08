# Iky — Personal AI Assistant for Android

**Iky** is a standalone Android personal assistant built with Flutter and Dart. It runs entirely on your phone with zero Python or remote backend servers: conversational AI powered by Gemini REST (with streaming replies and function calling), calm ElevenLabs voice synthesis, on-device SQLite storage, Android Keystore-protected email credentials, exact spoken task reminders, morning briefings, and Google/local Calendar access.

---

## Features

- **On-Device AI Assistant**: Streaming Gemini chat with multi-turn tool calling for tasks, reminders, emails, calendar agenda, preferences, and web search.
- **Natural Spoken Voice**: Curated ElevenLabs voices (**Alice**, **Lily**, **Sarah**) with sentence-level streaming playback, local disk caching, and automatic mute/low-volume detection.
- **Standalone Reminders & Morning Briefings**: Exact Android alarms (`SCHEDULE_EXACT_ALARM`) + WorkManager safety-net recovery + reboot rescheduling, **`Done`** and **`Snooze 10 min`** notification actions, and automatic chat history logging.
- **Email & Calendar Integrations**: Connect via **Google Sign-In** (Gmail & Google Calendar REST) or independently via **Gmail App Password** (IMAP/SMTP) and Android system calendar (`device_calendar`).
- **Privacy & Security**: Encrypted SQLite storage via **SQLCipher** (`sqflite_sqlcipher` + Android Keystore key), Android Keystore-protected email credentials, `allowBackup="false"` and strict HTTPS (`usesCleartextTraffic="false"`), redacting `SafeLogger`, optional biometric/PIN App Lock with 30s background timeout, `FLAG_SECURE` recent-apps cover, **What Iky shares** sheet, **Delete all my data** wipe, and optional Cloudflare Worker key proxy (`proxy/`). Light & Dark Material themes; 12-hour AM/PM and 24-hour time formats.

---

## Screenshots

Place UI screenshots under [docs/screenshots/](docs/screenshots/):

| Home | Chat | Tasks & Routines | Settings |
| :---: | :---: | :---: | :---: |
| *Coming soon (`docs/screenshots/home.png`)* | *Coming soon (`docs/screenshots/chat.png`)* | *Coming soon (`docs/screenshots/tasks.png`)* | *Coming soon (`docs/screenshots/settings.png`)* |

---

## Tech Stack

| Layer | Choice |
| :--- | :--- |
| Framework | Flutter & Dart (`app/`) |
| State Management | `provider` |
| AI Engine | Gemini REST API (SSE streaming + function calling, startup `ListModels` discovery) |
| Voice Output | ElevenLabs TTS REST (`eleven_turbo_v2_5`) + `audioplayers` |
| Speech Input | `speech_to_text` |
| Local Storage | `sqflite_sqlcipher` (AES-256 SQLCipher + WAL mode + `task_audit_log`), `shared_preferences`, `flutter_secure_storage` |
| Background & Alarms | `android_alarm_manager_plus`, `flutter_local_notifications`, `workmanager` |
| Email & Calendar | `google_sign_in` + Gmail/Calendar REST, `enough_mail` (IMAP/SMTP), `device_calendar` |

---

## Repository Layout

```text
Iky-Bot/
  README.md
  CHANGELOG.md
  .gitignore / .gitattributes / .editorconfig
  app/                  # Standalone Flutter Android project
    env.example.json
    android/
      key.properties.example
  docs/                 # Setup, architecture, Google OAuth, release & troubleshooting guides
    screenshots/
  scripts/              # Local build-config, proxy token & signed release scripts
  proxy/                # Optional Cloudflare Worker API key proxy (zero vendor keys in APK)
  .github/              # GitHub Actions CI, gitleaks & Dependabot configuration
```

> **Note**: The legacy Python backend (`v1.x`) is archived on the `archive/backend-v1` branch and `archive/backend-v1-snapshot` tag and is no longer required or used on `main`.

---

## Quick Start

1. **Copy environment template** in `app/`:
   - Copy `app/env.example.json` to `app/env.json` (gitignored) and add your compile-time API keys, **or** place keys in a gitignored root `.env` and run `.\scripts\make_env_json.ps1`.
2. **Fetch dependencies & run checks**:
   ```powershell
   cd app
   flutter pub get
   flutter analyze --no-fatal-infos
   flutter test --reporter expanded
   ```
3. **Run on an Android phone or emulator**:
   ```powershell
   flutter run --dart-define-from-file=env.json
   ```

See [docs/setup.md](docs/setup.md) for full details on Android SDK setup, release signing (`app/android/key.properties.example`), and Google Cloud OAuth configuration ([docs/google-setup.md](docs/google-setup.md)).

---

## Building & Releasing

Build and verify a signed `arm64-v8a` release APK named `IkyBot-<version>-arm64.apk`:

```powershell
.\scripts\release.ps1 -Version 2.0.5 -SkipUpload
```

See [docs/release-process.md](docs/release-process.md) for release steps and manual GitHub Releases upload (`Releases -> Draft a new release -> attach APK -> Publish`).

---

## Documentation

- [Security Architecture](docs/security.md)
- [Cloudflare Proxy Setup](docs/proxy-setup.md)
- [Setup & Local Build](docs/setup.md)
- [On-Device Architecture](docs/architecture.md)
- [Google Sign-In & Calendar OAuth Setup](docs/google-setup.md)
- [Release Process](docs/release-process.md)
- [Troubleshooting](docs/troubleshooting.md)
- [Changelog](CHANGELOG.md)

---

## FAQ

**Does Iky need a backend server or Docker container?**  
No. Since v2.0.0, all AI calls, voice synthesis, email/calendar sync, SQLite storage, and reminder scheduling run directly on your Android phone.

**Can I use Gmail without setting up a Google Cloud Console project?**  
Yes. Tap **"Use an app password instead"** during onboarding or in **Settings → Connected Accounts** to connect Gmail over IMAP/SMTP directly.

**How do app updates work?**  
Open **Settings → About → Check for updates** to launch the GitHub Releases page in your phone's browser (`releases/latest`), download the latest APK, and tap it to install. No GitHub tokens or background self-install permissions are bundled in the app.
