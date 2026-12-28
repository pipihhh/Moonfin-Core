import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/app_update_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/widgets/app_update_banner.dart';
import 'package:moonfin/ui/widgets/status_banner_pill.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Widget wrap(Future<DesktopUpdateInfo?> Function() check) {
    return MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: AppUpdateBanner(checkForUpdate: check)),
    );
  }

  final update = DesktopUpdateInfo(
    version: '2.3.3',
    downloadUri: Uri.parse('https://example.invalid/Moonfin.apk'),
    releaseNotesUrl: 'https://example.invalid/notes',
  );

  testWidgets('shows the version, then dismisses itself', (tester) async {
    await tester.pumpWidget(wrap(() async => update));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(StatusBannerPill), findsOneWidget);
    expect(find.textContaining('2.3.3'), findsOneWidget);

    // Past the auto-dismiss timer the banner leaves on its own, untouched.
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();

    expect(find.byType(StatusBannerPill), findsNothing);
  });

  testWidgets('a TV banner says where to update', (tester) async {
    PlatformDetection.setTvMode(true);
    addTearDown(() => PlatformDetection.setTvMode(false));
    await tester.pumpWidget(wrap(() async => update));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(
      find.text('Settings → About → Check for Updates'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('Download on an Android phone opens the update dialog', (
    tester,
  ) async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    addTearDown(GetIt.instance.reset);

    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // Above the navigator, as the app places it.
        builder: (context, child) => Stack(
          children: [
            child!,
            Material(
              child: AppUpdateBanner(
                checkForUpdate: () async => update,
                navigatorContext: () => navigator.currentContext,
              ),
            ),
          ],
        ),
        home: const SizedBox.shrink(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byType(BannerActionCapsule));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('v2.3.3 Available'), findsOneWidget);
    expect(find.text('Read Release Notes'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('stays hidden when there is no update', (tester) async {
    await tester.pumpWidget(wrap(() async => null));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(StatusBannerPill), findsNothing);
  });

  testWidgets('a failed check leaves the banner hidden', (tester) async {
    await tester.pumpWidget(wrap(() async => throw Exception('offline')));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(StatusBannerPill), findsNothing);
  });
}
