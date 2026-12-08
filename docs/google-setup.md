# Google Sign-In & Calendar OAuth Setup

Iky supports connecting Gmail and Google Calendar in two ways:
1. **Continue with Google** (`google_sign_in` + REST APIs)
2. **Use an app password instead** (Gmail IMAP/SMTP + native Android system calendar — no Google Cloud project required)

---

## Setting Up Google Cloud Console (for "Continue with Google")

Android verifies Google Sign-In requests against an **Android OAuth 2.0 Client ID** matching both your app's Android package name and its signing certificate SHA-1.

1. Open [Google Cloud Console](https://console.cloud.google.com/) and select or create a project.
2. **Enable APIs**: Go to **APIs & Services → Library** and enable:
   - **Gmail API**
   - **Google Calendar API** *(optional, if using Google Calendar REST fallback)*
3. **Configure OAuth Consent Screen**:
   - Choose **External** (for personal use) and fill in basic app info.
   - Add scopes:
     - `https://www.googleapis.com/auth/gmail.readonly`
     - `https://www.googleapis.com/auth/gmail.send`
     - `https://www.googleapis.com/auth/calendar.readonly` *(optional)*
   - Under **Test users**, add every Google account email you plan to sign in with while the app remains in **Testing** status.
4. **Create Android OAuth Client ID**:
   - Go to **APIs & Services → Credentials → Create Credentials → OAuth client ID → Android**.
   - **Package name**: `<your.android.package>` *(set to match `applicationId` in `app/android/app/build.gradle.kts`)*
   - **SHA-1 certificate fingerprint**: obtain it from your release keystore (`keys/`):
     ```powershell
     keytool -list -v -keystore keys\your-release.jks -alias your-alias
     ```
     Copy the `SHA1` fingerprint into Google Cloud Console.
5. *(Optional)* **Web Client ID (`GOOGLE_WEB_CLIENT_ID`)**:
   - If needed for token audience configuration, create a **Web application** OAuth client ID in the same project and set `GOOGLE_WEB_CLIENT_ID` in `.env` or `app/env.json` before building.

---

## Independent Alternative (No Cloud Console Setup Needed)

If Google Sign-In returns a configuration error or you prefer a simpler route:
- **Email**: Generate a 16-character Google **App Password** under Google Account Security (requires 2-Step Verification) and enter it under **Use an app password instead**. Spaces are stripped automatically.
- **Calendar**: Grant Android's native Calendar permission in **Onboarding** or **Settings → Connected Accounts → Calendar → Allow**.
