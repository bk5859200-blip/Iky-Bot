# Changelog

All notable changes to **Iky** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [2.0.4] - 2026-12-08

### Added
- Token-free **Check for updates** link in **Settings → About** opening the GitHub Releases page in the external browser via `url_launcher`.
- Android media volume and ringer checks (`iky/system` `getAudioState`), showing `"Your phone volume is muted"` when volume is muted or very low.
- Background notification **`Done`** and **`Snooze 10 min`** actions wired with `ActionBroadcastReceiver`, plus automatic `"Reminder: <task> - <note>"` persistence into Chat SQLite history and WorkManager due-reminder safety-net recovery.
- Unrestricted battery optimization guidance in Settings and silent Google session restoration on app resume and WorkManager runs.
- `PopScope` back-button handling across onboarding and main tabs, plus portrait orientation lock.

### Changed
- Kept only curated ElevenLabs voices (**Alice** default, **Lily**, **Sarah**) and migrated legacy selections cleanly to Alice.
- Hardened Google Sign-In persistence across app updates (`SharedPreferences` backup email + `clearAuthCache()` refresh) with **Retry** and **Use app password instead** recovery actions.
- Standardized optional spoken-name label to **Pronunciation (optional)** and cleaned UI copy of developer/configuration terminology.
- Restructured repository (`frontend/` moved to `app/`, `backend/` archived on `archive/backend-v1`, added `docs/`, `CHANGELOG.md`, templates, and GitHub Actions CI).

### Removed
- Removed custom/locked voice handling and all `"My voice"` / paid-plan notices.
- Removed `GITHUB_REPO` / `GITHUB_TOKEN` configuration, in-app APK downloader/installer (`iky/installer`), `REQUEST_INSTALL_PACKAGES`, and `FileProvider`.
- Fixed Chat speech-to-text callback wiring (`onFinalResult` / `onPartialResult`).

## [2.0.3] - 2026-12-07

### Added
- Editable profile name (`1..24` Unicode characters) and optional spoken pronunciation with live **Hear it** preview and automatic TTS cache invalidation.
- Native `WRITE_CALENDAR` + `READ_CALENDAR` permission flow with permanent-denial detection, resume auto-refresh, and **Use my Google Calendar** REST fallback.
- SQLite WAL mode, `busy_timeout`, `task_audit_log` mutation auditing, and a **Completed** task filter preserving fired one-time reminders.

### Fixed
- Preserved full Gemini response parts (`thoughtSignature` and `functionCall.id`) on multi-turn tool calls, resolving HTTP 400 errors on email summaries.
- Removed remaining personal defaults so onboarding and Replay Welcome Guide start empty.

## [2.0.2] - 2026-12-06

### Added
- Startup `ListModels` discovery to select and cache the fastest available Flash/Flash-Lite model with `thinkingBudget: 0` and streaming SSE replies.
- Google Sign-In flow (`google_sign_in`) for Gmail access alongside App Password support.
- 12-hour AM/PM formatting by default with a 24-hour clock toggle in Settings.
- Hidden 7-tap **Diagnostic Log** sheet accessible from **Settings → About → Version**.
- Dark theme (`ThemeMode.light`, `dark`, `system`) and separated network vs HTTP vs timeout error handling.

## [2.0.1] - 2026-12-06

### Added
- Curated ElevenLabs voice synthesis (`eleven_turbo_v2_5`) with sentence splitting, early playback, markdown/time speech normalization, and per-sentence MP3 caching.
- **Preview Voice** control in Settings and on-device exact alarm scheduling (`android_alarm_manager_plus`).

### Removed
- Removed system/phone TTS fallback (`flutter_tts`) in favor of ElevenLabs voice output with non-intrusive fallback feedback.

## [2.0.0] - 2026-12-05

### Changed
- Rebuilt Iky into a 100% standalone on-device Flutter/Dart Android application with zero runtime backend server dependency.
- Added local SQLite persistence (`sqflite`), Android Keystore secret storage (`flutter_secure_storage`), direct Gemini REST function calling, Gmail IMAP/SMTP + iCal support, and local notification scheduling.
