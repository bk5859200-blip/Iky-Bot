import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class AppUpdaterService extends ChangeNotifier {
  static const String releasesPageUrl =
      'https://github.com/bk5859200-blip/Iky-Bot/releases/latest';

  final bool _skipPlatformInit;
  final String? _versionOverride;
  final Future<bool> Function(Uri uri)? _launchUrlOverride;

  String _currentVersion = '2.0.5';
  String _buildNumber = '205';

  AppUpdaterService({
    bool skipPlatformInit = false,
    String? versionOverride,
    Future<bool> Function(Uri uri)? launchUrlOverride,
  })  : _skipPlatformInit = skipPlatformInit,
        _versionOverride = versionOverride,
        _launchUrlOverride = launchUrlOverride {
    if (versionOverride != null && versionOverride.trim().isNotEmpty) {
      _currentVersion = normalizeVersion(versionOverride);
    }
  }

  String get currentVersion => _currentVersion;
  String get buildNumber => _buildNumber;

  Future<void> initialize() async {
    if (!_skipPlatformInit && _versionOverride == null) {
      try {
        final info = await PackageInfo.fromPlatform();
        if (info.version.isNotEmpty) {
          _currentVersion = normalizeVersion(info.version);
        }
        if (info.buildNumber.isNotEmpty) {
          _buildNumber = info.buildNumber;
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  static String normalizeVersion(String raw) {
    var clean = raw.trim();
    if (clean.startsWith('v') || clean.startsWith('V')) {
      clean = clean.substring(1);
    }
    final plusIdx = clean.indexOf('+');
    if (plusIdx != -1) {
      clean = clean.substring(0, plusIdx);
    }
    final dashIdx = clean.indexOf('-');
    if (dashIdx != -1) {
      clean = clean.substring(0, dashIdx);
    }
    return clean.trim();
  }

  Future<bool> openReleasesPage() async {
    final uri = Uri.parse(releasesPageUrl);
    try {
      if (_launchUrlOverride != null) {
        return await _launchUrlOverride!(uri);
      }
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
