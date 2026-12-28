import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/app_update_download.dart';
import 'package:moonfin/data/services/app_update_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/widgets/app_update_dialog.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const channel = MethodChannel('org.moonfin.androidtv/platform');
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final update = DesktopUpdateInfo(
    version: '9.0.0',
    downloadUri: Uri.parse('https://example.invalid/Moonfin.apk'),
    releaseNotesUrl: 'https://example.invalid/notes',
  );

  late List<String> calls;
  late List<bool> skippedChecks;
  late List<String> installResults;
  late bool hasPermissionScreen;
  late int fetches;
  late Completer<File> download;
  late UpdateDownloadCancel token;
  late void Function(double progress) reportProgress;
  late AppLocalizations l10n;

  setUp(() async {
    // The dialog's Cancel row reads the preferences.
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));

    calls = [];
    skippedChecks = [];
    installResults = ['started'];
    hasPermissionScreen = true;
    fetches = 0;
    PlatformDetection.setTvMode(true);
  });
  tearDown(() async {
    PlatformDetection.setTvMode(false);
    await GetIt.instance.reset();
  });

  Future<File> fakeFetch(
    DesktopUpdateInfo _, {
    required void Function(double progress) onProgress,
    required UpdateDownloadCancel cancel,
  }) {
    fetches++;
    download = Completer<File>();
    reportProgress = onProgress;
    token = cancel;
    return download.future;
  }

  Future<void> open(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      if (call.method == 'installApk') {
        skippedChecks.add(
          (call.arguments as Map)['skipPermissionCheck'] as bool,
        );
      }
      return switch (call.method) {
        'installApk' =>
          installResults.length > 1
              ? installResults.removeAt(0)
              : installResults.single,
        'openInstallPermissionSettings' => hasPermissionScreen,
        _ => null,
      };
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) {
              l10n = AppLocalizations.of(context);
              return TextButton(
                onPressed: () =>
                    showAppUpdateDialog(context, update, fetchApk: fakeFetch),
                child: const Text('open'),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Presses OK on the remote, so only the focused control reacts.
  Future<void> pressOk(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> finishDownload(WidgetTester tester) async {
    download.complete(File('/cache/updates/moonfin-9.0.0.apk'));
    await tester.pumpAndSettle();
  }

  testWidgets('a TV downloads with the remote and opens the installer', (
    tester,
  ) async {
    await open(tester);
    await pressOk(tester);

    reportProgress(0.4);
    await tester.pump();
    expect(find.text('40%'), findsOneWidget);
    expect(calls, isEmpty);

    await finishDownload(tester);
    expect(calls, ['installApk']);
    expect(find.text(l10n.updateInstallerOpened), findsOneWidget);

    // The install button has focus, to reopen a dismissed installer.
    await pressOk(tester);
    expect(calls, ['installApk', 'installApk']);
    expect(fetches, 1);
  }, variant: android);

  testWidgets('holding OK does not act on the dialog it opens', (tester) async {
    await open(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 500));

    expect(fetches, 1);
    expect(token.isCancelled, isFalse);
    expect(find.text(l10n.downloadingUpdate), findsOneWidget);
  }, variant: android);

  testWidgets('a key still held when the dialog opens does nothing', (
    tester,
  ) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await open(tester);

    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    expect(fetches, 0);
    expect(find.text(l10n.readReleaseNotes), findsOneWidget);
  }, variant: android);

  testWidgets('Back cancels a running download', (tester) async {
    await open(tester);
    await pressOk(tester);
    expect(token.isCancelled, isFalse);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(token.isCancelled, isTrue);
    expect(find.text(l10n.downloadingUpdate), findsNothing);
  }, variant: android);

  testWidgets('the Cancel button has focus while downloading', (tester) async {
    await open(tester);
    await pressOk(tester);
    await pressOk(tester);
    await tester.pumpAndSettle();

    expect(token.isCancelled, isTrue);
    expect(find.text(l10n.downloadingUpdate), findsNothing);
  }, variant: android);

  testWidgets(
    'installs after permission is granted, without downloading again',
    (tester) async {
      installResults = ['needsPermission', 'started'];
      await open(tester);
      await pressOk(tester);
      await finishDownload(tester);
      expect(find.text(l10n.updateNeedsInstallPermission), findsOneWidget);

      await pressOk(tester);
      expect(calls.last, 'openInstallPermissionSettings');

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();

      expect(calls, [
        'installApk',
        'openInstallPermissionSettings',
        'installApk',
      ]);
      expect(find.text(l10n.updateInstallerOpened), findsOneWidget);
      expect(fetches, 1);
    },
    variant: android,
  );

  testWidgets('explains what to do when there is no permission screen', (
    tester,
  ) async {
    installResults = ['needsPermission', 'started'];
    hasPermissionScreen = false;
    await open(tester);
    await pressOk(tester);
    await finishDownload(tester);
    await pressOk(tester);
    await tester.pumpAndSettle();
    expect(find.text(l10n.updateNoPermissionScreen), findsOneWidget);

    // With nowhere to grant it, the system installer gets to decide.
    await pressOk(tester);
    expect(calls.last, 'installApk');
    expect(skippedChecks, [false, true]);
    expect(find.text(l10n.updateInstallerOpened), findsOneWidget);
  }, variant: android);

  testWidgets('a failed verification offers a retry', (tester) async {
    await open(tester);
    await pressOk(tester);
    download.completeError(const UpdateVerificationFailed());
    await tester.pumpAndSettle();
    expect(find.text(l10n.updateVerificationFailed), findsOneWidget);

    await pressOk(tester);
    expect(fetches, 2);
    await finishDownload(tester);
    expect(calls, ['installApk']);
  }, variant: android);

  testWidgets('release notes without a browser show the address', (
    tester,
  ) async {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      launcher,
      (_) async => throw PlatformException(code: 'ACTIVITY_NOT_FOUND'),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        launcher,
        null,
      ),
    );
    await open(tester);
    await tester.tap(find.text(l10n.readReleaseNotes));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.text(l10n.updateLinkNotOpened(update.releaseNotesUrl)),
      findsOneWidget,
    );
  }, variant: android);
}
