import 'package:flutter/foundation.dart';

/// Redacting logger used across background & UI services.
/// Disabled by default in release builds; every entry passes through [redact].
class SafeLogger {
  static bool enableInRelease = false;
  static String _sensitiveName = '';

  static void registerSensitiveName(String name) {
    final clean = name.trim();
    if (clean.length >= 2) {
      _sensitiveName = clean;
    } else {
      _sensitiveName = '';
    }
  }

  static void warn(String tag, String message) {
    if (!kDebugMode && !enableInRelease) return;
    debugPrint('[$tag] ${redact(message)}');
  }

  static String redact(String raw) {
    var out = raw;
    out = out.replaceAll(RegExp(r'AIza[0-9A-Za-z\-_]{20,}'), '[REDACTED_KEY]');
    out = out.replaceAll(RegExp(r'sk_[0-9A-Za-z]{16,}'), '[REDACTED_KEY]');
    out = out.replaceAll(RegExp(r'ya29\.[0-9A-Za-z\-_\.]+'), '[REDACTED_TOKEN]');
    out = out.replaceAll(RegExp(r'GOCSPX-[0-9A-Za-z\-_]{12,}'), '[REDACTED_SECRET]');
    out = out.replaceAll(RegExp(r'ghp_[0-9A-Za-z]{16,}'), '[REDACTED_GH]');
    out = out.replaceAll(RegExp(r'github_pat_[0-9A-Za-z_]{16,}'), '[REDACTED_GH]');
    out = out.replaceAll(
      RegExp(r'Bearer\s+[A-Za-z0-9\-_\.~+/=]{12,}', caseSensitive: false),
      'Bearer [REDACTED_TOKEN]',
    );
    out = out.replaceAll(
      RegExp(
        r'(password|passwd|app_password|xi-api-key|x-iky-token)\s*[:=]\s*[^\s,;]+',
        caseSensitive: false,
      ),
      r'$1=[REDACTED]',
    );
    out = out.replaceAll(
      RegExp(r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}'),
      '[REDACTED_EMAIL]',
    );
    if (!kDebugMode && _sensitiveName.length >= 2) {
      out = out.replaceAll(
        RegExp(RegExp.escape(_sensitiveName), caseSensitive: false),
        '[REDACTED_USER]',
      );
    }
    return out;
  }
}
