# Security Policy

## Supported Versions

| Version | Supported |
| :--- | :---: |
| `2.0.x` (`app/`) | ✅ |
| `1.x` (`archive/backend-v1`) | ❌ *(archived, unsupported)* |

---

## Security Architecture Summary

- **Android Keystore at Rest**: User credentials (Google OAuth access tokens, Gmail App Passwords, calendar feed URLs, SQLite encryption key) are stored via `flutter_secure_storage` using Android `EncryptedSharedPreferences` / Keystore.
- **Transport Security**: `usesCleartextTraffic="false"` paired with `network_security_config.xml` restricts network calls to HTTPS using system CAs only.
- **No Backup Leakage**: `android:allowBackup="false"` and backup extraction rules exclude all app databases and shared preferences from cloud/ADB backups.
- **Proxy Mode Option**: Deployable Cloudflare Worker (`proxy/`) holds vendor API keys (`GEMINI_API_KEY`, `ELEVENLABS_API_KEY`) server-side so no vendor key ships inside release APKs.

---

## Reporting a Vulnerability

If you discover a security issue or credential exposure in this repository:

1. **Do not** open a public issue containing keys, tokens, stack traces with secrets, or reproducible exploit payloads.
2. Open a private security advisory under the repository's **Security → Advisories → New draft security advisory** page (or contact the repository owner privately).
3. Include affected component (`app/`, `proxy/`, `scripts/`), app version, and minimal reproduction steps.

You should receive an initial response within 72 hours, along with rotation/remediation guidance if a key or token could be affected.
