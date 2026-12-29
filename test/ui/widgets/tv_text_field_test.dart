import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/store/client_certificate_store.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/settings/settings_side_panel.dart';
import 'package:moonfin/ui/widgets/overlay_sheet.dart';
import 'package:moonfin/ui/widgets/tv_text_field.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCertificateStore extends Mock implements ClientCertificateStore {}

class _MockSessionRepository extends Mock implements SessionRepository {}

class _FakePhone implements KeyboardPhone {
  @override
  void open({
    required String Function() readText,
    required ValueChanged<String> onText,
    required VoidCallback onSubmit,
  }) {}

  @override
  Widget buildPage(BuildContext context) => const SizedBox();

  @override
  void close() {}
}

/// The caret blinks for as long as a field has focus, so pumpAndSettle never
/// returns here.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await _settle(tester);
}

Future<void> _type(WidgetTester tester, String text) async {
  for (final letter in text.split('')) {
    await tester.tap(find.text(letter));
    await tester.pump();
  }
}

Future<void> _done(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.check_rounded));
  await _settle(tester);
}

InputPurpose _openPurpose(WidgetTester tester) =>
    tester.widget<CustomKeyboard>(find.byType(CustomKeyboard)).inputPurpose;

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    ),
  );
  await _settle(tester);
}

void main() {
  setUp(() => PlatformDetection.setInterfaceLayout(InterfaceLayout.tv));

  tearDown(() async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    CustomKeyboard.phone = null;
    await GetIt.instance.reset();
  });

  testWidgets('a password typed over a dialog goes back with Done', (
    tester,
  ) async {
    CustomKeyboard.phone = _FakePhone();
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    String? result;
    await _pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            autofocus: true,
            onPressed: () async {
              result = await showFocusRestoringDialog<String>(
                context: context,
                builder: (context) => AlertDialog(
                  content: TvTextField(
                    controller: controller,
                    autofocus: true,
                    inputPurpose: InputPurpose.password,
                    hint: 'Password',
                    onSubmitted: (value) => Navigator.of(context).pop(value),
                  ),
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byType(CustomKeyboard), findsNothing);

    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byType(CustomKeyboard), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(_openPurpose(tester), InputPurpose.password);
    expect(find.byIcon(Icons.qr_code_2_rounded), findsNothing);

    await _type(tester, 'xyz');
    expect(
      tester
          .widgetList<RichText>(find.byType(RichText))
          .where((text) => text.text.toPlainText().contains('xyz')),
      isEmpty,
    );
    await _done(tester);

    expect(result, 'xyz');
    expect(find.byType(CustomKeyboard), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Back closes only the keyboard and leaves the field', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final below = FocusNode();
    addTearDown(below.dispose);
    var submitted = 0;
    await _pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            autofocus: true,
            onPressed: () => showFocusRestoringDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                content: TvTextField(
                  controller: controller,
                  autofocus: true,
                  inputPurpose: InputPurpose.text,
                  hint: 'Name',
                  onSubmitted: (_) => submitted++,
                ),
                actions: [
                  TextButton(
                    focusNode: below,
                    onPressed: () {},
                    child: const Text('save'),
                  ),
                ],
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await _press(tester, LogicalKeyboardKey.select);
    await _press(tester, LogicalKeyboardKey.select);
    await _type(tester, 'ab');
    await _press(tester, LogicalKeyboardKey.escape);

    expect(find.byType(CustomKeyboard), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(controller.text, 'ab');
    expect(submitted, 0);

    // Still on the field: OK opens it again, and Down leaves it.
    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byType(CustomKeyboard), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.escape);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(below.hasPrimaryFocus, isTrue);
  });

  testWidgets('the certificate host is typed as an address', (tester) async {
    final store = _MockCertificateStore();
    when(store.getAll).thenAnswer((_) async => []);
    GetIt.instance.registerSingleton<ClientCertificateStore>(store);
    GetIt.instance.registerSingleton<SessionRepository>(
      _MockSessionRepository(),
    );
    await _registerPreferences();
    CustomKeyboard.phone = _FakePhone();
    await _pump(tester, clientCertificatesScreenForTesting());

    // The add tile, then the field in the prompt.
    await _press(tester, LogicalKeyboardKey.select);
    await _press(tester, LogicalKeyboardKey.select);
    expect(_openPurpose(tester), InputPurpose.url);
    // An address may be scanned in, unlike a password.
    expect(find.byIcon(Icons.qr_code_2_rounded), findsOneWidget);
    await _type(tester, 'nas.lan');
    await _done(tester);

    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    expect(find.text(l10n.clientCertHost('nas.lan')), findsOneWidget);
  });

  testWidgets('an address setting is typed and saved with the remote', (
    tester,
  ) async {
    final prefs = await _registerPreferences();
    final preference = UserPreferences.customMpvConfPath;
    await _pump(
      tester,
      Scaffold(body: editableStringTileForTesting(preference)),
    );

    Focus.of(tester.element(find.text(preference.key))).requestFocus();
    await _settle(tester);
    await _press(tester, LogicalKeyboardKey.select);
    await _press(tester, LogicalKeyboardKey.select);
    expect(_openPurpose(tester), InputPurpose.url);
    await _type(tester, 'nas.lan');
    await _done(tester);
    expect(find.byType(CustomKeyboard), findsNothing);
    expect(find.byType(TvTextField), findsOneWidget);

    // Down lands on one of the two buttons, and Save is the right-hand one.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byType(TvTextField), findsNothing);
    expect(prefs.get(preference), 'nas.lan');
  });
}

Future<UserPreferences> _registerPreferences() async {
  SharedPreferences.setMockInitialValues({});
  final store = PreferenceStore();
  await store.init();
  final prefs = UserPreferences(store);
  GetIt.instance.registerSingleton<PreferenceStore>(store);
  GetIt.instance.registerSingleton<UserPreferences>(prefs);
  return prefs;
}
