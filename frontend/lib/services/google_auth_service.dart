import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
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

/// Manages Android Google Sign-In with Gmail + read-only Google Calendar scopes.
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
  final bool _skipPlatformInit;
  GoogleSignIn? _googleSignIn;

  GoogleAuthService(
    this._secrets, {
    bool skipPlatformInit = false,
  }) : _skipPlatformInit = skipPlatformInit {
    if (!skipPlatformInit && !kIsWeb) {
      _googleSignIn = GoogleSignIn(scopes: gmailScopes);
    }
  }

  Future<GoogleAuthResult> signIn() async {
    if (_skipPlatformInit || kIsWeb || _googleSignIn == null) {
      return const GoogleAuthResult(
        ok: false,
        message: 'Google Sign-In requires an Android device.',
      );
    }

    try {
      final account = await _googleSignIn!.signIn();
      if (account == null) {
        return const GoogleAuthResult(
          ok: false,
          message: 'Google Sign-In was cancelled.',
        );
      }

      final granted = await _googleSignIn!.requestScopes(gmailScopes);
      final auth = await account.authentication;
      final token = (auth.accessToken ?? '').trim();

      if (token.isEmpty) {
        DiagnosticLogService.instance.log(
          'GoogleAuth',
          'Signed in cleanly, but accessToken was empty (granted=$granted).',
        );
        return const GoogleAuthResult(
          ok: false,
          message:
              'Google connected without Gmail permission. Tap Continue with Google again and allow access.',
        );
      }

      await _secrets.saveGoogleAccount(
        email: account.email,
        accessToken: token,
      );
      DiagnosticLogService.instance.log(
        'GoogleAuth',
        'Connected Google account cleanly.',
      );
      return GoogleAuthResult(
        ok: true,
        email: account.email,
        accessToken: token,
        message: 'Connected ${account.email} via Google!',
      );
    } on PlatformException catch (e) {
      final raw = '${e.code}: ${e.message ?? ''}'.trim();
      DiagnosticLogService.instance.log('GoogleAuth', 'PlatformException $raw');

      final low = raw.toLowerCase();
      if (low.contains('10') ||
          low.contains('developer_error') ||
          low.contains('sign_in_failed') ||
          low.contains('12500')) {
        return const GoogleAuthResult(
          ok: false,
          message:
              'Google Sign-In needs OAuth setup in Google Cloud Console for this app ID first. You can use an app password below in the meantime.',
        );
      }
      if (low.contains('network_error') || low.contains('7:')) {
        return const GoogleAuthResult(
          ok: false,
          message:
              'No internet connection right now. Check Wi-Fi or mobile data and try again.',
        );
      }
      return const GoogleAuthResult(
        ok: false,
        message:
            'Could not finish Google Sign-In right now. You can retry or use an app password below.',
      );
    } catch (e) {
      DiagnosticLogService.instance.log('GoogleAuth', 'Error: ${e.runtimeType}');
      return const GoogleAuthResult(
        ok: false,
        message:
            'Google Sign-In is unavailable on this device right now. Try an app password below.',
      );
    }
  }

  Future<bool> requestCalendarScope() async {
    if (_skipPlatformInit || kIsWeb || _googleSignIn == null) return false;
    try {
      var account = _googleSignIn!.currentUser;
      account ??= await _googleSignIn!.signInSilently();
      account ??= await _googleSignIn!.signIn();
      if (account == null) return false;
      final granted = await _googleSignIn!.requestScopes([calendarScope]);
      final auth = await account.authentication;
      final token = (auth.accessToken ?? '').trim();
      if (token.isNotEmpty) {
        await _secrets.saveGoogleAccount(
          email: account.email,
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

  Future<String?> refreshAccessToken() async {
    if (_skipPlatformInit || kIsWeb || _googleSignIn == null) {
      return _secrets.googleAccessToken.isNotEmpty
          ? _secrets.googleAccessToken
          : null;
    }
    try {
      final account = await _googleSignIn!.signInSilently();
      if (account != null) {
        final auth = await account.authentication;
        final token = (auth.accessToken ?? '').trim();
        if (token.isNotEmpty) {
          await _secrets.saveGoogleAccount(
            email: account.email,
            accessToken: token,
          );
          return token;
        }
      }
    } catch (e) {
      DiagnosticLogService.instance.log(
        'GoogleAuth',
        'Silent token refresh failed: ${e.runtimeType}',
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
