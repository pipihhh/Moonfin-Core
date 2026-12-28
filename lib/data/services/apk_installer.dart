import 'package:flutter/services.dart';

enum ApkInstallResult { started, needsPermission, failed }

/// Opens Android's system installer, implemented in MainActivity.
class ApkInstaller {
  const ApkInstaller();

  static const _channel = MethodChannel('org.moonfin.androidtv/platform');

  /// With [skipPermissionCheck] the system installer decides by itself, for
  /// devices that have nowhere to grant the permission.
  Future<ApkInstallResult> install(
    String path, {
    bool skipPermissionCheck = false,
  }) async {
    try {
      final result = await _channel.invokeMethod<String>('installApk', {
        'path': path,
        'skipPermissionCheck': skipPermissionCheck,
      });
      return switch (result) {
        'started' => ApkInstallResult.started,
        'needsPermission' => ApkInstallResult.needsPermission,
        _ => ApkInstallResult.failed,
      };
    } on PlatformException {
      return ApkInstallResult.failed;
    }
  }

  /// False when this device has no screen for allowing installs.
  Future<bool> openPermissionSettings() async {
    try {
      return await _channel.invokeMethod<bool>(
            'openInstallPermissionSettings',
          ) ??
          false;
    } on PlatformException {
      return false;
    }
  }
}
