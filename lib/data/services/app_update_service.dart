import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../../preference/user_preferences.dart';
import '../../util/app_distribution.dart';
import 'app_update_download.dart';

enum DesktopUpdateCheckStatus {
  updateAvailable,
  upToDate,
  checkFailed,
  unsupportedPlatform,
  managedByStore,
  disabledByPreference,
  rateLimited,
  alreadyNotified,
}

class DesktopUpdateCheckResult {
  final DesktopUpdateCheckStatus status;
  final DesktopUpdateInfo? update;

  const DesktopUpdateCheckResult({
    required this.status,
    this.update,
  });
}

class DesktopUpdateInfo {
  final String version;

  /// Direct download link for the matching release asset, or the releases page
  /// when there is no single asset to pick (e.g. Linux).
  final Uri downloadUri;
  final String releaseNotesUrl;

  /// The asset's hash from the release, to check a download against.
  final String? sha256;

  const DesktopUpdateInfo({
    required this.version,
    required this.downloadUri,
    required this.releaseNotesUrl,
    this.sha256,
  });
}

class AppUpdateService {
  AppUpdateService(
    this._store,
    this._userPreferences, {
    @visibleForTesting Uri? latestReleaseUri,
    @visibleForTesting bool? supportsInAppUpdates,
  }) : _latestReleaseUri = latestReleaseUri,
       _supportsInAppUpdates = supportsInAppUpdates;

  /// Null outside tests, where the build and GitHub decide.
  final Uri? _latestReleaseUri;
  final bool? _supportsInAppUpdates;

  static const _latestReleaseHost = 'api.github.com';
  static const _defaultReleaseRepo = 'pipihhh/Moonfin-Core';
  static const _releaseRepoOverride = String.fromEnvironment('UPDATE_REPO');
  static String get releaseRepo {
    final trimmed = _releaseRepoOverride.trim();
    return trimmed.isEmpty ? _defaultReleaseRepo : trimmed;
  }

  static String get _latestReleasePath => '/repos/$releaseRepo/releases/latest';
  static String get _latestReleaseHtmlUrl =>
      'https://github.com/$releaseRepo/releases/latest';
  static const _checkCooldown = Duration(hours: 24);

  static const _lastCheckMsKey = 'app_update_last_check_ms';
  static const _lastNotifiedVersionKey = 'app_update_last_notified_version';

  /// Installers that deliver their own updates. The distribution channel only
  /// records which artifact a build came from, and stores that redistribute the
  /// sideload APK unchanged (the Amazon Appstore does) would otherwise offer a
  /// GitHub download they can never install.
  static const _storeInstallerPackages = <String>{
    'com.android.vending',
    'com.amazon.venezia',
    'com.sec.android.app.samsungapps',
    'com.huawei.appmarket',
    'com.xiaomi.mipicks',
    'org.fdroid.fdroid',
    'org.fdroid.basic',
    'com.looker.droidify',
    'com.machiav3lli.fdroid',
  };

  static bool isStoreInstaller(String? installer) {
    return _storeInstallerPackages.contains(
      installer?.trim().toLowerCase() ?? '',
    );
  }

  final PreferenceStore _store;
  final UserPreferences _userPreferences;

  Future<DesktopUpdateInfo?> checkForUpdateIfDue() async {
    final result = await _checkForUpdate(
      enforceCooldown: true,
      respectNotificationPreference: true,
      suppressIfAlreadyNotified: true,
    );
    return result.update;
  }

  Future<DesktopUpdateInfo?> checkForUpdateNow() async {
    final result = await checkForUpdateNowDetailed();
    return result.update;
  }

  Future<DesktopUpdateCheckResult> checkForUpdateNowDetailed() {
    return _checkForUpdate(
      enforceCooldown: false,
      respectNotificationPreference: false,
      suppressIfAlreadyNotified: false,
    );
  }

  Future<DesktopUpdateCheckResult> _checkForUpdate({
    required bool enforceCooldown,
    required bool respectNotificationPreference,
    required bool suppressIfAlreadyNotified,
  }) async {
    if (!(_supportsInAppUpdates ?? AppDistribution.supportsInAppUpdates)) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.unsupportedPlatform,
      );
    }

    if (await _isStoreInstalled()) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.managedByStore,
      );
    }

    await _deleteInstalledApks();

    if (respectNotificationPreference) {
      final notificationsEnabled = _userPreferences.get(UserPreferences.updateNotificationsEnabled);
      if (!notificationsEnabled) {
        return const DesktopUpdateCheckResult(
          status: DesktopUpdateCheckStatus.disabledByPreference,
        );
      }
    }

    final now = DateTime.now().toUtc();
    final lastCheckMs = _store.getInt(_lastCheckMsKey);
    if (enforceCooldown && lastCheckMs != null && lastCheckMs > 0) {
      final lastCheckAt = DateTime.fromMillisecondsSinceEpoch(lastCheckMs, isUtc: true);
      if (now.difference(lastCheckAt) < _checkCooldown) {
        return const DesktopUpdateCheckResult(
          status: DesktopUpdateCheckStatus.rateLimited,
        );
      }
    }

    final release = await _fetchLatestRelease();
    if (release == null) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.checkFailed,
      );
    }

    // Only an answered check starts the cooldown, so a launch without a
    // network doesn't put the next one off for a day.
    await _store.setInt(_lastCheckMsKey, now.millisecondsSinceEpoch);

    final currentVersion = await _currentAppVersion();
    if (!_isNewerVersion(release.version, currentVersion)) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.upToDate,
      );
    }

    final lastNotified = _store.getString(_lastNotifiedVersionKey);
    if (suppressIfAlreadyNotified &&
        _normalizeVersion(lastNotified) == _normalizeVersion(release.version)) {
      return const DesktopUpdateCheckResult(
        status: DesktopUpdateCheckStatus.alreadyNotified,
      );
    }

    await _store.setString(_lastNotifiedVersionKey, release.version);

    final asset = _selectAsset(release.assets);
    return DesktopUpdateCheckResult(
      status: DesktopUpdateCheckStatus.updateAvailable,
      update: DesktopUpdateInfo(
        version: release.version,
        downloadUri: asset != null
            ? Uri.parse(asset.downloadUrl)
            : Uri.parse(release.releaseNotesUrl),
        releaseNotesUrl: release.releaseNotesUrl,
        sha256: asset?.sha256,
      ),
    );
  }

  /// Drops the downloaded update once it has been installed.
  Future<void> _deleteInstalledApks() async {
    if (AppDistribution.channel != DistributionChannel.apk) return;

    try {
      await deleteOutdatedUpdateApks(
        cacheDir: await getTemporaryDirectory(),
        currentVersion: await _currentAppVersion(),
      );
    } catch (e) {
      debugPrint('Could not delete old update files: $e');
    }
  }

  /// Whether a store installed this copy. Only the Android APK channel can end
  /// up store-installed while still carrying the in-app updater.
  Future<bool> _isStoreInstalled() async {
    if (AppDistribution.channel != DistributionChannel.apk) return false;

    try {
      final packageInfo = await PackageInfo.fromPlatform();
      return isStoreInstaller(packageInfo.installerStore);
    } catch (_) {
      return false;
    }
  }

  Future<String> _currentAppVersion() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final version = packageInfo.version.trim();
      if (version.isNotEmpty) {
        return version;
      }
    } catch (_) {}
    return '0.0.0';
  }

  Future<_LatestRelease?> _fetchLatestRelease() async {
    final client = HttpClient()
      ..userAgent = 'MoonfinUpdateChecker/1.0'
      ..connectionTimeout = const Duration(seconds: 10);

    try {
      final request = await client.getUrl(
        _latestReleaseUri ??
            Uri.https(_latestReleaseHost, _latestReleasePath),
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');

      final response = await request.close().timeout(const Duration(seconds: 10));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        return null;
      }

      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }

      final tagName = decoded['tag_name']?.toString();
      if (tagName == null || tagName.trim().isEmpty) {
        return null;
      }

      final htmlUrl = decoded['html_url']?.toString() ?? _latestReleaseHtmlUrl;

      final assetsJson = decoded['assets'];
      final assets = <_ReleaseAsset>[];
      if (assetsJson is List) {
        for (final asset in assetsJson) {
          if (asset is! Map) {
            continue;
          }
          final name = asset['name']?.toString();
          final downloadUrl = asset['browser_download_url']?.toString();
          if (name == null || name.isEmpty || downloadUrl == null || downloadUrl.isEmpty) {
            continue;
          }
          assets.add(
            _ReleaseAsset(
              name: name,
              downloadUrl: downloadUrl,
              sha256: sha256FromDigest(asset['digest']?.toString()),
            ),
          );
        }
      }

      return _LatestRelease(version: tagName, assets: assets, releaseNotesUrl: htmlUrl);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// The hex hash from a GitHub asset digest such as `sha256:ab12...`.
  @visibleForTesting
  static String? sha256FromDigest(String? digest) {
    const prefix = 'sha256:';
    if (digest == null || !digest.startsWith(prefix)) return null;
    final hex = digest.substring(prefix.length).trim().toLowerCase();
    return hex.isEmpty ? null : hex;
  }

  /// Asset to download for this build's channel, or null when there is no
  /// single asset to pick (Linux) or none matched.
  _ReleaseAsset? _selectAsset(List<_ReleaseAsset> assets) {
    if (assets.isEmpty) return null;

    switch (AppDistribution.channel) {
      case DistributionChannel.apk:
        return _firstByExtension(assets, const ['.apk']);
      case DistributionChannel.macosDmg:
        return _firstByExtension(assets, const ['.dmg']);
      case DistributionChannel.windows:
        final isArm64 = Platform.version.toLowerCase().contains('windows_arm64');
        if (isArm64) {
          return _firstWhere(assets, '.exe', requireSubstring: 'arm64') ??
              _firstByExtension(assets, const ['.exe']);
        } else {
          return _firstWhere(assets, '.exe', excludeSubstring: 'arm64') ??
              _firstByExtension(assets, const ['.exe']);
        }
      default:
        return null;
    }
  }

  _ReleaseAsset? _firstWhere(
    List<_ReleaseAsset> assets,
    String extension, {
    String? requireSubstring,
    String? excludeSubstring,
  }) {
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      if (!lower.endsWith(extension)) continue;
      if (requireSubstring != null && !lower.contains(requireSubstring)) continue;
      if (excludeSubstring != null && lower.contains(excludeSubstring)) continue;
      return asset;
    }
    return null;
  }

  _ReleaseAsset? _firstByExtension(List<_ReleaseAsset> assets, List<String> preferredExtensions) {
    for (final extension in preferredExtensions) {
      for (final asset in assets) {
        if (asset.name.toLowerCase().endsWith(extension)) {
          return asset;
        }
      }
    }
    return null;
  }

  bool _isNewerVersion(String candidate, String current) =>
      isNewerVersion(candidate, current);

  static bool isNewerVersion(String candidate, String current) {
    final candidateParts = _parseSemverCore(candidate);
    final currentParts = _parseSemverCore(current);
    final maxLength = candidateParts.length > currentParts.length
        ? candidateParts.length
        : currentParts.length;

    for (var i = 0; i < maxLength; i++) {
      final left = i < candidateParts.length ? candidateParts[i] : 0;
      final right = i < currentParts.length ? currentParts[i] : 0;
      if (left > right) {
        return true;
      }
      if (left < right) {
        return false;
      }
    }

    return _isNewerSuffix(candidate, current);
  }

  static bool _isNewerSuffix(String candidate, String current) {
    final left = _parsePrereleaseSegments(candidate);
    final right = _parsePrereleaseSegments(current);
    if (left.isEmpty || right.isEmpty) {
      return false;
    }

    final shared = left.length < right.length ? left.length : right.length;
    for (var i = 0; i < shared; i++) {
      final a = left[i];
      final b = right[i];
      if (a == b) continue;
      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) {
        return aNum > bNum;
      }
      return false;
    }

    // e.g. 3.1.2-pipihhh.1 > 3.1.2-pipihhh
    if (left.length > right.length) {
      final nextNum = int.tryParse(left[shared]);
      return nextNum != null && nextNum > 0;
    }
    return false;
  }

  static List<String> _parsePrereleaseSegments(String raw) {
    final normalized = _normalizeVersionStatic(raw);
    final withoutBuild = normalized.split('+').first;
    final dashIndex = withoutBuild.indexOf('-');
    if (dashIndex < 0 || dashIndex + 1 >= withoutBuild.length) {
      return const [];
    }
    return withoutBuild
        .substring(dashIndex + 1)
        .split('.')
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static List<int> _parseSemverCore(String raw) {
    final normalized = _normalizeVersionStatic(raw);
    if (normalized.isEmpty) {
      return const [0, 0, 0];
    }

    final core = normalized.split('-').first.split('+').first;
    final pieces = core.split('.');
    final numbers = <int>[];
    for (final piece in pieces) {
      final value = int.tryParse(piece.replaceAll(RegExp(r'[^0-9]'), ''));
      numbers.add(value ?? 0);
    }
    while (numbers.length < 3) {
      numbers.add(0);
    }
    return numbers;
  }

  String _normalizeVersion(String? raw) => _normalizeVersionStatic(raw);

  static String _normalizeVersionStatic(String? raw) {
    if (raw == null) {
      return '';
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
      return trimmed.substring(1);
    }
    return trimmed;
  }
}

class _LatestRelease {
  final String version;
  final List<_ReleaseAsset> assets;
  final String releaseNotesUrl;

  const _LatestRelease({
    required this.version,
    required this.assets,
    required this.releaseNotesUrl,
  });
}

class _ReleaseAsset {
  final String name;
  final String downloadUrl;
  final String? sha256;

  const _ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    this.sha256,
  });
}
