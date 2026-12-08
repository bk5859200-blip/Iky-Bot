# Changelog

All notable changes to **Iky** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [2.0.4] - 2026-12-08

### Added
- **Bring-Your-Own Keys (`build 205`, Public GitHub Release Edition)**: Removed all bundled vendor API keys from public builds. User Gemini and optional ElevenLabs API keys are verified against vendor endpoints (`ListModels` with `x-goog-api-key` header; minimal ElevenLabs `Hi` TTS check) and stored exclusively in Android Keystore via a unified async accessor shared across UI and background/alarm isolates.
- **Required Gemini Onboarding Step & Mid-Use Recovery**: Added 3-step Google AI Studio onboarding screen with paste, show/hide eye, soft `AIza`/`AQ.` format warning, privacy notice, and **Fix AI Key** recovery action in Chat if removed or rejected mid-use.
- **Optional ElevenLabs Voice Key**: Added optional voice key setup with Alice/Lily/Sarah voices locked behind `"Add a voice key to hear Iky"` until verified; text-only mode works quietly with standard notification sounds.
- **Guided Email Without Google Sign-In**: Hid `"Continue with Google"` and `"Use my Google Calendar"` on public builds (`GOOGLE_WEB_CLIENT_ID` empty), added guided 3-step Gmail App Password flow (2-Step Verification link, App Passwords link, IMAP verification with specific plain-language error guidance + Gmail IMAP link), plus `"Other email provider"` custom IMAP/SMTP setup and clickable **Connect Email** prompt in Chat when unlinked.
- **Settings → Connections & Security Hardening**: Unified **Connections** card (AI with masked key + Change/Remove, Voice with masked key + Add/Change/Remove, Email Connect/Disconnect, Calendar Allow/Refresh); SQLCipher database encryption (`sqflite_sqlcipher`), hardened `AndroidManifest.xml` (`allowBackup="false"`, `usesCleartextTraffic="false"`, `exported="false"` on Iky receivers/services), redacting `SafeLogger`, 30s App Lock timeout, `FLAG_SECURE` recent-apps cover, plain-language **What Iky shares** sheet, and **Delete all my data** full wipe.
- **Token-Free GitHub Releases Updater**: Added automatic GitHub Releases check (`bk5859200-blip/Iky-Bot`, zero auth tokens, 6h cache, silent 24h launch check), semantic version compare, `device_info_plus` ABI APK matching (`arm64-v8a` / `armeabi-v7a`), `SHA256SUMS.txt` checksum copy, browser download install hint, Home dismissible update banner, and Settings tab indicator dot.
- **Repository & Release Guards**: Added `.gitleaks.toml`, pre-commit hook (`scripts/hooks/pre-commit`), CI `gitleaks` history scan job, `SECURITY.md`, Dependabot, and public-by-default split-ABI build + APK binary secret scanner in `scripts/release.ps1`.

## [2.0.3] - 2026-12-07

### Added
- Editable profile name (`1..24` Unicode characters) and optional spoken pronunciation with live **Hear it** preview and automatic TTS cache invalidation.
- Native `WRITE_CALENDAR` + `READ_CALENDAR` permission flow with permanent-denial detection, resume auto-refresh, and Google Calendar REST fallback.
- SQLite WAL mode, `busy_timeout`, `task_audit_log` mutation auditing, and a **Completed** task filter preserving fired one-time reminders.

### Fixed
- Preserved full Gemini response parts (`thoughtSignature` and `functionCall.id`) on multi-turn tool calls, resolving HTTP 400 errors on email summaries.
- Removed personal defaults so onboarding and Replay Welcome Guide start empty.

## [2.0.2] - 2026-12-06

### Added
- Startup `ListModels` discovery to select and cache the fastest available Flash/Flash-Lite model with `thinkingBudget: 0` and streaming SSE replies.
- Google Sign-In flow alongside App Password support, 12-hour AM/PM default formatting, dark theme, and 7-tap hidden diagnostic log.

## [2.0.1] - 2026-12-06

### Added
- Curated ElevenLabs voice synthesis (`eleven_turbo_v2_5`) with sentence splitting, early playback, speech normalization, and per-sentence MP3 caching.

### Removed
- Removed system/phone TTS fallback (`flutter_tts`).

## [2.0.0] - 2026-12-05

### Changed
- Rebuilt Iky as a 100% standalone Flutter + Dart Android application without requiring a Python backend.
