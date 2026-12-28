import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/apk_installer.dart';
import '../../data/services/app_update_download.dart';
import '../../data/services/app_update_service.dart';
import '../../l10n/app_localizations.dart';
import '../../util/focus/dpad_keys.dart';
import '../../util/platform_detection.dart';
import 'track_selector_dialog.dart';

/// Gets the update's APK onto the device. Replaced in tests.
typedef UpdateApkFetcher =
    Future<File> Function(
      DesktopUpdateInfo update, {
      required void Function(double progress) onProgress,
      required UpdateDownloadCancel cancel,
    });

Future<File> _fetchApkIntoCache(
  DesktopUpdateInfo update, {
  required void Function(double progress) onProgress,
  required UpdateDownloadCancel cancel,
}) async => fetchUpdateApk(
  cacheDir: await getTemporaryDirectory(),
  update: update,
  onProgress: onProgress,
  cancel: cancel,
);

/// Checks for an update and shows the dialog or an appropriate snackbar.
Future<void> checkAndShowUpdateResult(BuildContext context) async {
  final result =
      await GetIt.instance<AppUpdateService>().checkForUpdateNowDetailed();
  if (!context.mounted) return;

  final update = result.update;
  if (update != null) {
    await showAppUpdateDialog(context, update);
    return;
  }

  final l10n = AppLocalizations.of(context);
  final message = switch (result.status) {
    DesktopUpdateCheckStatus.upToDate => l10n.youAreUpToDate,
    DesktopUpdateCheckStatus.checkFailed => l10n.couldNotCheckForUpdates,
    DesktopUpdateCheckStatus.unsupportedPlatform => l10n.updateChecksNotSupported,
    DesktopUpdateCheckStatus.managedByStore => l10n.updateChecksNotSupported,
    DesktopUpdateCheckStatus.disabledByPreference => l10n.updateNotificationsDisabled,
    DesktopUpdateCheckStatus.rateLimited => l10n.pleaseWaitBeforeChecking,
    DesktopUpdateCheckStatus.alreadyNotified => l10n.latestUpdateAlreadyShown,
    DesktopUpdateCheckStatus.updateAvailable => l10n.updateAvailable,
  };
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
  );
}

Future<void> showAppUpdateDialog(
  BuildContext context,
  DesktopUpdateInfo update, {
  UpdateApkFetcher fetchApk = _fetchApkIntoCache,
}) async {
  final l10n = AppLocalizations.of(context);
  // Only the APK channel reaches this on Android. Without an APK asset the
  // link is the releases page, which still opens in a browser.
  final installsInApp =
      PlatformDetection.isAndroid &&
      update.downloadUri.isScheme('https') &&
      update.downloadUri.path.toLowerCase().endsWith('.apk');
  final offersDownload = installsInApp || !PlatformDetection.isTV;

  final choice = await showStyledPlayerDialog<String>(
    context,
    title: l10n.updateAvailableTitle(update.version),
    showCancel: true,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (offersDownload)
          _UpdateOption(
            icon: Icons.download_rounded,
            label: l10n.download,
            value: 'download',
            autofocus: PlatformDetection.isTV,
          ),
        _UpdateOption(
          icon: Icons.article_outlined,
          label: l10n.readReleaseNotes,
          value: 'notes',
          autofocus: PlatformDetection.isTV && !offersDownload,
        ),
      ],
    ),
  );

  if (choice == null || !context.mounted) return;

  if (choice == 'download' &&
      Platform.isWindows &&
      update.downloadUri.isScheme('https')) {
    await _downloadAndInstallWindowsUpdate(context, update);
    return;
  }

  if (choice == 'download' && installsInApp) {
    await showStyledPlayerDialog<void>(
      context,
      title: l10n.updateAvailableTitle(update.version),
      barrierDismissible: false,
      builder: (_) => _ApkUpdateBody(update: update, fetchApk: fetchApk),
    );
    return;
  }

  final uri =
      choice == 'notes' ? Uri.parse(update.releaseNotesUrl) : update.downloadUri;
  var opened = false;
  try {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (e) {
    debugPrint('Could not open $uri: $e');
  }
  // TVs often have no browser, so show the address to visit elsewhere.
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.updateLinkNotOpened(uri.toString())),
        duration: const Duration(seconds: 10),
      ),
    );
  }
}

Future<void> _downloadAndInstallWindowsUpdate(
  BuildContext context,
  DesktopUpdateInfo update,
) async {
  final l10n = AppLocalizations.of(context);
  final valueNotifier = ValueNotifier<double>(0.0);
  final errorNotifier = ValueNotifier<String?>(null);

  showStyledPlayerDialog<void>(
    context,
    title: l10n.updating,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      canPop: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: AnimatedBuilder(
          animation: Listenable.merge([valueNotifier, errorNotifier]),
          builder: (context, child) {
            final error = errorNotifier.value;
            if (error != null) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    error,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 14),
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.bottomRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      child: Text(
                        l10n.close,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ],
              );
            }

            final progress = valueNotifier.value;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(
                  value: progress,
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.blueAccent),
                ),
                const SizedBox(height: 12),
                Text(
                  '${(progress * 100).toStringAsFixed(0)}%',
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );

  try {
    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}${Platform.pathSeparator}moonfin_updater.exe');
    if (await file.exists()) {
      await file.delete();
    }

    await downloadUpdate(
      uri: update.downloadUri,
      target: file,
      sha256Hex: update.sha256,
      onProgress: (progress) => valueNotifier.value = progress,
    );

    await Process.start(
      file.path,
      [],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  } catch (e) {
    debugPrint('Windows in-app update failed: $e');
    errorNotifier.value = l10n.updateDownloadFailed;
  }
}

enum _ApkStage {
  downloading,
  downloadFailed,
  verificationFailed,
  installerOpened,
  installFailed,
  needsPermission,
  noPermissionScreen,
}

/// Downloads the APK and hands it to the system installer. Closing the dialog,
/// with Back included, cancels a running download.
class _ApkUpdateBody extends StatefulWidget {
  final DesktopUpdateInfo update;
  final UpdateApkFetcher fetchApk;

  const _ApkUpdateBody({required this.update, required this.fetchApk});

  @override
  State<_ApkUpdateBody> createState() => _ApkUpdateBodyState();
}

class _ApkUpdateBodyState extends State<_ApkUpdateBody> {
  static const _installer = ApkInstaller();

  // Shared by the main button of every stage, so focus follows stage changes.
  final _primaryFocus = FocusNode();
  late final AppLifecycleListener _lifecycle;
  UpdateDownloadCancel _cancel = UpdateDownloadCancel();
  _ApkStage _stage = _ApkStage.downloading;
  double _progress = 0;
  File? _apk;
  bool _noPermissionScreen = false;

  @override
  void initState() {
    super.initState();
    // Coming back from the permission screen carries on with the install.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_stage == _ApkStage.needsPermission) _install();
      },
    );
    _download();
  }

  @override
  void dispose() {
    _cancel.cancel();
    _lifecycle.dispose();
    _primaryFocus.dispose();
    super.dispose();
  }

  void _show(_ApkStage stage) {
    if (!mounted) return;
    setState(() => _stage = stage);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _primaryFocus.requestFocus();
    });
  }

  Future<void> _download() async {
    final cancel = _cancel = UpdateDownloadCancel();
    _progress = 0;
    _show(_ApkStage.downloading);
    try {
      _apk = await widget.fetchApk(
        widget.update,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress.clamp(0, 1));
        },
        cancel: cancel,
      );
    } on UpdateDownloadCancelled {
      return;
    } on UpdateVerificationFailed {
      _show(_ApkStage.verificationFailed);
      return;
    } catch (e) {
      debugPrint('Update download failed: $e');
      _show(_ApkStage.downloadFailed);
      return;
    }
    if (mounted) await _install();
  }

  Future<void> _install() async {
    final result = await _installer.install(
      _apk!.path,
      skipPermissionCheck: _noPermissionScreen,
    );
    _show(switch (result) {
      ApkInstallResult.started => _ApkStage.installerOpened,
      ApkInstallResult.needsPermission => _ApkStage.needsPermission,
      ApkInstallResult.failed => _ApkStage.installFailed,
    });
  }

  Future<void> _openPermissionSettings() async {
    if (!await _installer.openPermissionSettings()) {
      _noPermissionScreen = true;
      _show(_ApkStage.noPermissionScreen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (message, action, onAction) = switch (_stage) {
      _ApkStage.downloading => (l10n.downloadingUpdate, null, null),
      _ApkStage.downloadFailed => (
        l10n.updateDownloadFailed,
        l10n.retry,
        _download,
      ),
      _ApkStage.verificationFailed => (
        l10n.updateVerificationFailed,
        l10n.retry,
        _download,
      ),
      _ApkStage.installerOpened => (
        l10n.updateInstallerOpened,
        l10n.install,
        _install,
      ),
      _ApkStage.installFailed => (
        l10n.updateInstallFailed,
        l10n.install,
        _install,
      ),
      _ApkStage.needsPermission => (
        l10n.updateNeedsInstallPermission,
        l10n.openSettings,
        _openPermissionSettings,
      ),
      _ApkStage.noPermissionScreen => (
        l10n.updateNoPermissionScreen,
        l10n.install,
        _install,
      ),
    };
    final downloading = _stage == _ApkStage.downloading;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            message,
            style: const TextStyle(color: Colors.white, fontSize: 15),
          ),
          if (downloading) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: _progress,
              backgroundColor: Colors.white24,
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.blueAccent),
            ),
            const SizedBox(height: 8),
            Text(
              '${(_progress * 100).toStringAsFixed(0)}%',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 12,
            runSpacing: 8,
            children: [
              if (action != null)
                _DialogButton(
                  label: action,
                  focusNode: _primaryFocus,
                  onPressed: onAction!,
                ),
              _DialogButton(
                label: downloading ? l10n.cancel : l10n.close,
                focusNode: downloading ? _primaryFocus : null,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Lets [child] act only on a fresh press of OK. A dialog opens while the key
/// that opened it may still be held, and its repeats and release must not reach
/// the button that just took focus.
class _FreshPressOnly extends StatelessWidget {
  final VoidCallback onPressed;
  final Widget child;

  const _FreshPressOnly({required this.onPressed, required this.child});

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (!event.logicalKey.isSelectKey) return KeyEventResult.ignored;
        if (event is KeyDownEvent) onPressed();
        return KeyEventResult.handled;
      },
      child: child,
    );
  }
}

class _DialogButton extends StatelessWidget {
  final String label;
  final FocusNode? focusNode;
  final VoidCallback onPressed;

  const _DialogButton({
    required this.label,
    required this.onPressed,
    this.focusNode,
  });

  @override
  Widget build(BuildContext context) {
    bool focused(Set<WidgetState> states) =>
        states.contains(WidgetState.focused);
    return _FreshPressOnly(
      onPressed: onPressed,
      child: TextButton(
        focusNode: focusNode,
        autofocus: focusNode != null,
        onPressed: onPressed,
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => focused(states) ? Colors.white : Colors.white10,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => focused(states) ? Colors.black : Colors.white,
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

class _UpdateOption extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool autofocus;

  const _UpdateOption({
    required this.icon,
    required this.label,
    required this.value,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    void choose() => Navigator.of(context).pop(value);
    return _FreshPressOnly(
      onPressed: choose,
      child: InkWell(
      autofocus: autofocus,
      focusColor: Colors.white24,
      onTap: choose,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 22, color: Colors.white70),
            const SizedBox(width: 16),
            Text(
              label,
              style: const TextStyle(fontSize: 15, color: Colors.white),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
