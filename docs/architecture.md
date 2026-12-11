# Architecture (Standalone On-Device Design)

Starting with **v2.0.0**, Iky operates 100% locally on the Android device inside `app/` with no companion server process.

---

## Component Overview

```text
+-------------------------------------------------------------------+
|                        Flutter UI Layer                           |
|  HomeScreen | ChatScreen | TasksScreen | SettingsScreen | Guide   |
+-------------------------------------------------------------------+
|                        Provider State                             |
|    ChatProvider  |  TaskProvider  |  SettingsProvider             |
+-------------------------------------------------------------------+
|                        Core Services                              |
|  GeminiAgentService  |  VoiceService  |  BriefingService          |
|  EmailService        |  CalendarService                           |
|  GoogleAuthService   |  SecretStoreService                        |
+-------------------------------------------------------------------+
|            Local Persistence, Scheduling & OS Bridges             |
|  LocalDbService (sqflite WAL)  |  AlarmAudioService               |
|  LocalNotificationService      |  BackgroundWorkerService         |
|  MainActivity MethodChannel ("iky/system")                        |
+-------------------------------------------------------------------+
```

---

## Subsystems

### 1. AI Conversation & Tool Calling (`GeminiAgentService`)
- Discovers available Gemini models at startup via `ListModels` (`discoverFastestModel()`), prefers the fastest Flash/Flash-Lite tier with `thinkingBudget: 0`, and caches the selection.
- Streams replies over Server-Sent Events (`streamGenerateContent?alt=sse`) directly from Dart `http`.
- Executes on-device function calls (`list_tasks`, `create_task`, `update_task`, `delete_task`, `read_unread_emails`, `search_emails`, `summarize_emails`, `draft_email`, `send_email` with explicit user confirmation, `get_today_agenda`, `web_search`).
- Preserves raw model response `parts` verbatim (`thoughtSignature` + `functionCall.id`) across tool-call turns to comply with Gemini API validation rules.

### 2. Spoken Voice Synthesis (`VoiceService`)
- Uses curated ElevenLabs premade voices (**Alice** default, **Lily**, **Sarah**) over `eleven_turbo_v2_5`.
- Cleans markdown, emoji, URLs, and time strings (`"07:00"` -> `"seven a.m."`), splits text into sentences, starts playback on the first sentence immediately, and caches synthesized MP3 segments under app support `tts_cache/` keyed by SHA-256 `(voiceId + sentence)`.
- Polls Android `AudioManager` via `MethodChannel("iky/system")` (`getAudioState`) before speaking to warn when media/ringer volume is muted or very low.

### 3. On-Device Storage (`LocalDbService` & `SecretStoreService`)
- **`sqflite` (WAL mode + `busy_timeout`)**: stores conversations, chat messages, scheduled tasks/routines, user preferences, processed email deduplication IDs, and `task_audit_log` (recording `create`, `fire`, `complete`, `snooze`, `audio_skip` events with caller metadata).
- **`flutter_secure_storage`**: encrypts user OAuth tokens, Gmail App Passwords, and calendar URLs via Android Keystore (`encryptedSharedPreferences: true`), backed up by non-secret email status flags in `SharedPreferences` so linked accounts survive app updates cleanly.

### 4. Exact Alarms, Notification Actions & Safety Net
- **`AlarmAudioService` (`android_alarm_manager_plus`)**: registers `RTC_WAKEUP` exact alarms (`allowWhileIdle: true`, `wakeup: true`) pointing to `@pragma('vm:entry-point') ikySpokenAlarmEntry`.
- On fire: displays an Android notification (`channel: iky_reminders`, title **`Reminder`**, **`Done`** & **`Snooze 10 min`** background actions via `ActionBroadcastReceiver`), appends `"Reminder: <task> - <note>"` directly to SQLite Chat, updates task status / schedules the next repeat occurrence, and plays cached ElevenLabs audio.
- **`BackgroundWorkerService` (`workmanager`)**: runs periodic checks every 15 minutes to catch any overdue reminder if OS Doze/alarm limits delayed delivery, silently restores Google Sign-In tokens, and refreshes upcoming notifications.
