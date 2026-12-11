# Troubleshooting

## Reminders Didn't Fire While Screen Was Locked
1. Open **Settings → Notifications & Reminders** inside Iky:
   - Ensure **Notifications**, **Exact Reminders**, and **Unrestricted Battery** show **Ready**.
   - On OEM phones (Samsung, Xiaomi, OnePlus, Vivo, Oppo), set battery usage for **Iky** to **Unrestricted** in Android System Settings.
2. Note: swiping an app from Android Recents preserves exact alarms, whereas **Force Stop** in Android Settings cancels OS pending alarms until the app is reopened.
3. Open the hidden **Diagnostic & Task Audit** sheet (tap **Version** 7 times in **Settings → About**) and switch to **Task History** to see `fire`, `snooze`, or `audio_skip` logs.

## `"Your phone volume is muted"` Toast Appears
Iky checks Android media volume (`STREAM_MUSIC`) and ringer mode before speaking replies or voice previews. Raise media volume using the phone's volume rocker so spoken updates can be heard.

## Google Sign-In Shows a Setup / Configuration Error
- Verify an Android OAuth Client ID exists in Google Cloud Console matching `applicationId` in `app/android/app/build.gradle.kts` and your release keystore's SHA-1 fingerprint ([Google Setup Guide](google-setup.md)).
- Confirm your Google account is listed under OAuth Consent Screen **Test users** if the app is in Testing mode.
- You can always connect immediately via **Use an app password instead** with a 16-character Gmail App Password.

## Calendar Shows "Permission needed"
- Tap **Allow** in **Settings → Connected Accounts → Calendar**.
- If previously denied twice, Android hides the popup — tap **Open Settings** in the dialog to enable Calendar permission manually, then return to Iky (status updates automatically on resume).

## Inspecting Errors Without Exposed UI Popups
Tap **Settings → About → Version** **7 times** to open the **Diagnostic & Task Audit** sheet. All entries redact API keys, tokens, and app passwords before logging.
