import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/settings/settings_side_panel.dart';
import 'package:moonfin/ui/util/tv_phone_input.dart';
import 'package:moonfin/ui/widgets/phone_input_page.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin/util/tv_ui_scale.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Has an address without a network.
class _FakePhone extends TvPhoneInput {
  String? address = 'http://192.168.100.100:28096/${'0123456789abcdef' * 2}';
  bool connected = false;

  @override
  Future<void> prepareCode() async {}

  @override
  String? get url => address;

  @override
  bool get failed => address == null;

  @override
  bool get phoneConnected => connected;

  void change(VoidCallback change) {
    change();
    notifyListeners();
  }
}

void main() {
  late _FakePhone phone;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance
      ..registerSingleton<PreferenceStore>(store)
      ..registerSingleton<UserPreferences>(UserPreferences(store));
    TestWidgetsFlutterBinding.ensureInitialized();
    CustomKeyboard.phone = phone = _FakePhone();
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
  });

  tearDown(() async {
    phone.dispose();
    CustomKeyboard.resetInputs();
    CustomTVTextField.usesSystemKeyboard = () => false;
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    await GetIt.instance.reset();
  });

  final page = find.byType(PhoneInputPage);
  final code = find.byType(QrImageView);

  Future<AppLocalizations> pump(
    WidgetTester tester,
    String language,
    Widget home,
  ) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => TvUiScale(child: child!),
        home: home,
      ),
    );
    await tester.pumpAndSettle();
    return lookupAppLocalizations(Locale(language));
  }

  void expectGoodPage(WidgetTester tester, AppLocalizations l10n) {
    expect(tester.takeException(), isNull);
    expect(tester.getRect(page), const Rect.fromLTWH(0, 0, 960, 540));
    final painted = find.descendant(
      of: code,
      matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is QrPainter,
      ),
    );
    expect(tester.getRect(painted).width, greaterThanOrEqualTo(300));
    final screen = tester.getRect(page);
    for (final text in [
      l10n.phoneRemoteTitle,
      l10n.phoneInputStepScan,
      l10n.phoneInputStepType,
      l10n.phoneInputStepKeep,
      l10n.phoneInputWaiting,
    ]) {
      final rect = tester.getRect(
        find.descendant(of: page, matching: find.text(text)),
      );
      expect(screen.expandToInclude(rect), screen, reason: text);
      expect(rect.overlaps(tester.getRect(code)), isFalse, reason: text);
    }
  }

  for (final language in ['en', 'zh']) {
    testWidgets('fits over the keyboard, and Back returns to it, in $language', (
      tester,
    ) async {
      final controller = KeyboardController()..show();
      final l10n = await pump(
        tester,
        language,
        Scaffold(
          body: CustomKeyboard(
            keyboardController: controller,
            focusNode: FocusNode(),
          ),
        ),
      );
      for (final close in [LogicalKeyboardKey.escape, LogicalKeyboardKey.select]) {
        await tester.tap(find.byIcon(Icons.qr_code_2_rounded));
        await tester.pumpAndSettle();
        expectGoodPage(tester, l10n);
        expect(find.text('q'), findsNothing);

        await tester.sendKeyEvent(close);
        await tester.pumpAndSettle();
        expect(page, findsNothing);
        expect(find.text('q'), findsOneWidget);
        expect(controller.isVisible, isTrue);
      }
    });

    testWidgets('opens from the settings and closes again, in $language', (
      tester,
    ) async {
      final l10n = await pump(
        tester,
        language,
        generalSettingsScreenForTesting(),
      );
      final item = find.text(l10n.phoneInputSettingSubtitle);
      await tester.scrollUntilVisible(
        item,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      for (final close in [LogicalKeyboardKey.escape, LogicalKeyboardKey.select]) {
        await tester.tap(item);
        await tester.pumpAndSettle();
        expectGoodPage(tester, l10n);

        await tester.sendKeyEvent(close);
        await tester.pumpAndSettle();
        expect(page, findsNothing);
        expect(item, findsOneWidget);
      }
    });
  }

  testWidgets('follows the phone, and says when none can get here', (
    tester,
  ) async {
    final l10n = await pump(tester, 'en', PhoneInputPage(phone: phone));
    expect(find.text(l10n.phoneInputWaiting), findsOneWidget);

    phone.change(() => phone.connected = true);
    await tester.pump();
    expect(find.text(l10n.phoneInputConnected), findsOneWidget);
    expect(find.text(l10n.phoneInputWaiting), findsNothing);

    phone.change(() => phone.address = null);
    await tester.pump();
    expect(find.text(l10n.phoneInputFailed), findsOneWidget);
    expect(code, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the settings leave it out where the system has the keyboard', (
    tester,
  ) async {
    CustomTVTextField.usesSystemKeyboard = () => true;
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
      await tester.pumpWidget(const SizedBox());
      final l10n = await pump(tester, 'en', generalSettingsScreenForTesting());
      expect(
        find.text(l10n.phoneInputSettingSubtitle, skipOffstage: false),
        findsNothing,
      );
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
