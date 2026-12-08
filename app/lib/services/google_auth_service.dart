import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'diagnostic_log_service.dart';
import 'secret_store_service.dart';

class GoogleAuthResult {
  final bool ok;
  final String? email;
  final String? accessToken;
  final String message;

  const GoogleAuthResult({
    required this.ok,
    this.email,
    this.accessToken,
    required this.message,
  });
}

/// Manages Android Google Sign-In with Gmail + read-only Google Calendar scopes,
/// automatic silent session restore, and Play Services cache clearing on token refresh.
class GoogleAuthService {
  static const List<String> gmailScopes = [
    'email',
    'https://www.googleapis.com/auth/gmail.readonly',
    'https://www.googleapis.com/auth/gmail.send',
    'https://www.googleapis.com/auth/calendar.readonly',
  ];

  static const String calendarScope =
      'https://www.googleapis.com/auth/calendar.readonly';

  final SecretStoreService _secrets;
  final http.Client? _httpClient;
  final bool _skipPlatformInit;
  GoogleSignIn? _googleSignIn;

  GoogleAuthService(
    this._secrets, {
    http.Client? httpClient,
    bool skipPlatformInit = false,
  })  : _httpClient = httpClient,
        _skipPlatformInit = skipPlatformInit {
    if (!skipPlatformInit && !kIsWeb) {
      final webId = _secrets.googleWebClientId;
      _googleSignIn = GoogleSignIn(
        scopes: gmailScopes,
        serverClientId: webId.isNotEmpty ? webId : null,
      );
    }
  }

  /// Silently restores the signed-in Google session at startup or background isolate
  /// so email/calendar stays connected seamlessly across restarts and app updates.
  Future<bool> restoreSessionSilently() async {
    if (_skipPlatformInit || kIsWeb || _googleSignIn == null) {
      return _secrets.hasGoogleAuth;
    }
    try {
      final account = await _googleSignIn!.signInSilently();
      if (account == null) {
        DiagnosticLogService.instance.log(
          'GoogleAuth',
          'Silent restore returned no signed-in account (saved=${_secrets.googleEmail.isNotEmpty}).',
        );
        return false;
      }
      final auth = await account.authentication;
      final token = (auth.accessToken ?? '').trim();
      if (token.isNotEmpty) {
        await _secrets.saveGoogleAccount(
          email: account.email,
          accessToken: token,
        );
        DiagnosticLogService.instance.log(
          'GoogleAuth',
          'Silent Google session restored cleanly.',
        );
        return true;
      }
    } catch (e) {
      DiagnosticLogService.instance.log(
        'GoogleAuth',
        'Silent restore failed: ${e.runtimeType} ($e)',
      );
    }
    return false;
  }

  Future<GoogleAuthResult> signIn() async {
    if (_skipPlatformInit || kIsWeb || _googleSignIn == null) {
      return const GoogleAuthResult(
        ok: false,
        message: 'Google sign-in works on Android devices.',
      );
    }

    try {
      DiagnosticLogService.instance.log(
        'GoogleAuth',
        'Starting Google Sign-In flow (webClientId=${_secrets.googleWebClientId.isNotEmpty}).',
      );
      final account = await _googleSignIn!.signIn();
      if (account == null) {
        DiagnosticLogService.instance.log(
          'GoogleAuth',
          'Sign-In returned null account (user cancelled or dismissed picker).',
        );
        return const GoogleAuthResult(
          ok: false,
          message: 'Sign-in was cancelled. Tap Retry or use an app password below.',
        );
      }

      var hasScopes = await _googleSignIn!.canAccessScopes(gmailScopes);
      if (!hasScopes) {
        hasScopes = await _googleSignIn!.requestScopes(gmailScopes);
      }

      final activeAccount = _googleSignIn!.currentUser ?? account;
      final auth = await activeAccount.authentication;
      var token = (auth.accessToken ?? '').trim();

      if (token.isEmpty) {
        // Clear any stale auth state once and re-acquire
        await activeAccount.clearAuthCache();
        final retryAuth = await activeAccount.authentication;
        token = (retryAuth.accessToken ?? '').trim();
      }

      if (token.isEmpty) {
        DiagnosticLogService.instance.log(
          'GoogleAuth',
          'Account picked, but accessToken remained empty (canAccessScopes=$hasScopes).',
        );
        return const GoogleAuthResult(
          ok: false,
          message:
              'Email access was not granted during sign-in. Tap Retry and allow email access, or use an app password below.',
        );
      }

      // Live preflight verify against Gmail profile so consent/test-user/API issues fail loudly now
      final verifyCode = await _verifyGmailToken(token);
      if (verifyCode != null && verifyCode != 200) {
        DiagnosticLogService.instance.log(
          'GoogleAuth',
          'Gmail profile verify failed HTTP $verifyCode (email=${activeAccount.email.isNotEmpty}).',
        );
        if (verifyCode == 401 || verifyCode == 403) {
          return const GoogleAuthResult(
            ok: false,
            message:
                'Your account needs Gmail permission enabled to read emails. Tap Retry or use an app password below.',
          );
        }
      }

      await _secrets.saveGoogleAccount(
        email: activeAccount.email,
        accessToken: token,
      );
      DiagnosticLogService.instance.log(
        'GoogleAuth',
        'Connected Google account cleanly (verify=${verifyCode ?? 'skipped'}).',
      );
      return GoogleAuthResult(
        ok: true,
        email: activeAccount.email,
        accessToken: token,
        message: 'Connected ${activeAccount.email} via Google!',
      );
    } on PlatformException catch (e) {
      final raw = '${e.code}: ${e.message ?? ''}'.trim();
      DiagnosticLogService.instance.log(
        'GoogleAuth',
        'PlatformException during sign-in -> $raw',
      );

      final low = raw.toLowerCase();
      if (low.contains('10') ||
          low.contains('developer_error') ||
          low.contains('sign_in_failed') ||
          low.contains('12500')) {
        return const GoogleAuthResult(
          ok: false,
          message:
              "Google sign-in isn't set up for this app yet. Tap Retry or use an app password below.",
        );
      }
      if (low.contains('12501') || low.contains('canceled') || low.contains('cancelled')) {
        return const GoogleAuthResult(
          ok: false,
          message: 'Sign-in was cancelled. Tap Retry or use an app password below.',
        );
      }
      if (low.contains('network_error') || low.contains('7:')) {
        return const GoogleAuthResult(
          ok: false,
          message:
              'Check your internet connection and tap Retry, or use an app password below.',
        );
      }
      return const GoogleAuthResult(
        ok: false,
        message:
            "Couldn't finish Google sign-in right now. Tap Retry or use an app password below.",
      );
    } catch (e) {
      DiagnosticLogService.instance.log(
        'GoogleAuth',
        'Unexpected sign-in error: ${e.runtimeType} ($e)',
      );
      return const GoogleAuthResult(
        ok: false,
        message:
            'Google sign-in is unavailable right now. Tap Retry or use an app password below.',
      );
    }
  }

  Future<int?> _verifyGmailToken(String token) async {
    final client = _httpClient ?? http.Client();
    try {
      final resp = await client
          .get(
            Uri.parse('https://gmail.googleapis.com/gmail/v1/users/me/profile'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 8));
      return resp.statusCode;
    } catch (e) {
      DiagnosticLogService.instance.log(
        'GoogleAuth',
        'Gmail profile check network error: ${e.runtimeType}',
      );
      return null;
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  Future<bool> requestCalendarScope() async {
    if (_skipPlatformInit || kIsWeb || _googleSignIn == null) return false;
    try {
      var account = _googleSignIn!.currentUser;
      account ??= await _googleSignIn!.signInSilently();
      account ??= await _googleSignIn!.signIn();
      if (account == null) return false;
      var granted = await _googleSignIn!.canAccessScopes([calendarScope]);
      if (!granted) {
        granted = await _googleSignIn!.requestScopes([calendarScope]);
      }
      final activeAccount = _googleSignIn!.currentUser ?? account;
      final auth = await activeAccount.authentication;
      final token = (auth.accessToken ?? '').trim();
      if (token.isNotEmpty) {
        await _secrets.saveGoogleAccount(
          email: activeAccount.email,
          accessToken: token,
        );
      }
      return granted && token.isNotEmpty;
    } catch (e) {
      DiagnosticLogService.instance.log(
        'GoogleAuth',
        'Calendar scope error: ${e.runtimeType}',
      );
      return false;
    }
  }

  Future<String?> refreshAccessToken({bool clearCache = true}) async {
    if (_skipPlatformInit || kIsWeb || _googleSignIn == null) {
      return _secrets.googleAccessToken.isNotEmpty
          ? _secrets.googleAccessToken
          : null;
    }
    try {
      var account = _googleSignIn!.currentUser;
      account ??= await _googleSignIn!.signInSilently();
      if (account != null) {
        if (clearCache) {
          await account.clearAuthCache();
        }
        final auth = await account.authentication;
        final token = (auth.accessToken ?? '').trim();
        if (token.isNotEmpty) {
          await _secrets.saveGoogleAccount(
            email: account.email,
            accessToken: token,
          );
          DiagnosticLogService.instance.log(
            'GoogleAuth',
            'Refreshed Google access token cleanly.',
          );
          return token;
        }
      }
    } catch (e) {
      DiagnosticLogService.instance.log(
        'GoogleAuth',
        'Silent refresh failed: ${e.runtimeType} ($e)',
      );
    }
    return _secrets.googleAccessToken.isNotEmpty
        ? _secrets.googleAccessToken
        : null;
  }

  Future<void> signOut() async {
    try {
      await _googleSignIn?.signOut();
    } catch (_) {}
    await _secrets.clearGoogleAccount();
  }
}
