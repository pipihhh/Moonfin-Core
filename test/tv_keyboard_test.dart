import 'dart:async';

import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _keyboardApp(
  KeyboardController controller, {
  InputPurpose purpose = InputPurpose.text,
  List<String> recents = const [],
  Locale? locale,
  bool obscureText = false,
}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: const [
      Locale('en'),
      Locale('fr'),
      Locale('de'),
      Locale('zh'),
    ],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Scaffold(
      body: CustomKeyboard(
        keyboardController: controller,
        focusNode: FocusNode(),
        inputPurpose: purpose,
        recentSuggestions: recents,
        obscureText: obscureText,
      ),
    ),
  );
}

const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _ok = LogicalKeyboardKey.enter;
const _escape = LogicalKeyboardKey.escape;

Future<void> _press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
  for (final key in keys) {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }
}

Future<void> _hold(WidgetTester tester, {int repeats = 1}) async {
  await tester.sendKeyDownEvent(_ok);
  await tester.pump();
  for (var i = 0; i < repeats; i++) {
    await tester.sendKeyRepeatEvent(_ok);
    await tester.pump();
  }
  await tester.sendKeyUpEvent(_ok);
  await tester.pump();
}

/// The line above the keys, with U+FFFC standing for the caret.
String _echo(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText))
    .map((text) => text.text.toPlainText())
    .firstWhere((text) => text.contains('\u{FFFC}'));

final _languageKey = find.text('中 / 英', findRichText: true);

/// The side in use is drawn larger.
bool _languageIsChinese(WidgetTester tester) {
  double? size;
  tester.widget<RichText>(_languageKey).text.visitChildren((span) {
    if (span is TextSpan && span.text == '中') size = span.style!.fontSize;
    return true;
  });
  return size == 17;
}

/// Stands in for the app's own Back handler, which sees each key first.
void _addAppBackHandler(KeyboardController controller) {
  bool appBack(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != _escape) return false;
    if (!(controller.dismissPopup?.call() ?? false)) controller.hide(false);
    return true;
  }

  HardwareKeyboard.instance.addHandler(appBack);
  addTearDown(() => HardwareKeyboard.instance.removeHandler(appBack));
}

void _mockClipboard(WidgetTester tester, String text) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async => call.method == 'Clipboard.getData'
        ? <String, dynamic>{'text': text}
        : null,
  );
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

void _offerPhone() => CustomKeyboard.phone = _FakePhone();

void _offerEverything() {
  CustomKeyboard.composer = _FakeComposer();
  CustomKeyboard.voice = _FakeVoice();
  _offerPhone();
}

/// Knows two spellings, and like the real engine has nothing for the rest.
class _FakeComposer implements TextComposer {
  String _picked = '';
  String _letters = '';

  @override
  bool get isComposing => _letters.isNotEmpty;

  @override
  String get composing => _picked + (_letters == 'nihao' ? "ni'hao" : _letters);

  @override
  List<String> get candidates => switch (_letters) {
    'nihao' => const ['你好', '拟好', '你'],
    'hao' => const ['好', '号'],
    'yi' => [for (var i = 0; i < 30; i++) '义$i'],
    _ => const [],
  };

  @override
  bool type(String letter) {
    if (!RegExp(r'^[a-z]$').hasMatch(letter)) return false;
    _letters += letter;
    return true;
  }

  @override
  void backspace() => _letters = _letters.substring(0, _letters.length - 1);

  @override
  String? choose(int index) {
    if (index >= candidates.length) return null;
    final text = _picked + candidates[index];
    if (_letters == 'nihao' && index == 2) {
      _picked = text;
      _letters = 'hao';
      return null;
    }
    reset();
    return text;
  }

  @override
  void reset() => _picked = _letters = '';
}

/// Records what the keyboard asks of it.
class _FakePhone implements KeyboardPhone {
  final log = <String>[];
  final openings =
      <
        ({
          String Function() readText,
          ValueChanged<String> onText,
          VoidCallback onSubmit,
        })
      >[];

  bool get isOpen => log.isNotEmpty && log.last == 'open';

  @override
  void open({
    required String Function() readText,
    required ValueChanged<String> onText,
    required VoidCallback onSubmit,
  }) {
    log.add('open');
    openings.add((readText: readText, onText: onText, onSubmit: onSubmit));
  }

  @override
  Widget buildPage(BuildContext context) => const _FakePhonePage();

  @override
  void close() => log.add('close');
}

/// Like the real one, stop does nothing until starting is over.
class _FakeVoice extends ChangeNotifier implements KeyboardVoice {
  Completer<void>? startGate;
  int starts = 0;
  late ValueChanged<String> onText;
  late ValueChanged<String> onError;

  @override
  bool isListening = false;

  @override
  bool isAvailable = true;

  @override
  Future<void> start({
    required BuildContext context,
    required ValueChanged<String> onText,
    required ValueChanged<String> onError,
  }) async {
    starts++;
    this.onText = onText;
    this.onError = onError;
    await startGate?.future;
    _setListening(true);
  }

  @override
  Future<void> stop() async {
    if (isListening) _setListening(false);
  }

  void fail(String message) {
    _setListening(false);
    onError(message);
  }

  void _setListening(bool value) {
    isListening = value;
    notifyListeners();
  }
}

class _FakePhonePage extends StatefulWidget {
  const _FakePhonePage();

  @override
  State<_FakePhonePage> createState() => _FakePhonePageState();
}

class _FakePhonePageState extends State<_FakePhonePage> {
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  tearDown(CustomKeyboard.resetInputs);

  group('KeyboardController cursor', () {
    test('inserts at the caret instead of appending', () {
      final controller = KeyboardController();
      controller.setText('moonfin');
      controller.moveCursor(-1);
      controller.moveCursor(-1);
      controller.moveCursor(-1);
      controller.addCharacter('X');
      expect(controller.text, 'moonXfin');
      expect(controller.cursor, 5);
    });

    test('backspace deletes before the caret only', () {
      final controller = KeyboardController();
      controller.setText('abc');
      controller.moveCursor(-1);
      controller.backspace();
      expect(controller.text, 'ac');
      expect(controller.cursor, 1);
      controller.backspace();
      controller.backspace();
      expect(controller.text, 'c');
      expect(controller.cursor, 0);
    });

    test('caret movement clamps at both ends', () {
      final controller = KeyboardController();
      controller.setText('ab');
      controller.moveCursor(1);
      expect(controller.cursor, 2);
      controller.moveCursor(-1);
      controller.moveCursor(-1);
      controller.moveCursor(-1);
      expect(controller.cursor, 0);
    });

    test('surrogate pairs move and delete as one character', () {
      final controller = KeyboardController();
      controller.setText('a\u{1F600}b');
      controller.moveCursor(-1);
      controller.moveCursor(-1);
      expect(controller.cursor, 1);
      controller.moveCursor(1);
      expect(controller.cursor, 3);
      controller.backspace();
      expect(controller.text, 'ab');
    });

    test('setText puts the caret at the end and clear resets it', () {
      final controller = KeyboardController();
      controller.setText('hello');
      expect(controller.cursor, 5);
      controller.clear();
      expect(controller.text, '');
      expect(controller.cursor, 0);
    });
  });

  group('KeyboardLayouts', () {
    test('locale picks the letter arrangement', () {
      expect(
        KeyboardLayouts.variantForLocale(const Locale('fr')),
        KeyboardLayoutVariant.azerty,
      );
      expect(
        KeyboardLayouts.variantForLocale(const Locale('de')),
        KeyboardLayoutVariant.qwertz,
      );
      expect(
        KeyboardLayouts.variantForLocale(const Locale('en')),
        KeyboardLayoutVariant.qwerty,
      );
      expect(
        KeyboardLayouts.variantForLocale(null),
        KeyboardLayoutVariant.qwerty,
      );
    });

    test('shifted layouts derive from the lowercase rows', () {
      final upper = KeyboardLayouts.upperFor(KeyboardLayoutVariant.azerty);
      expect(upper[0].first, 'A');
      expect(upper[1].last, 'M');
      final qwertyUpper = KeyboardLayouts.upperFor(
        KeyboardLayoutVariant.qwerty,
      );
      expect(qwertyUpper[1].last, '"');
      expect(qwertyUpper[2], ['Z', 'X', 'C', 'V', 'B', 'N', 'M', ',']);
    });
  });

  group('CustomKeyboard widget', () {
    testWidgets('caret keys let a character land mid-word', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();

      await tester.tap(find.text('a'));
      await tester.tap(find.text('b'));
      await tester.tap(find.byIcon(Icons.chevron_left_rounded));
      await tester.tap(find.text('c'));
      await tester.pump();

      expect(controller.text, 'acb');
    });

    testWidgets('paste inserts sanitized clipboard text', (tester) async {
      final controller = KeyboardController()..show();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': 'https://demo.moonfin.org\n'};
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.content_paste_rounded));
      await tester.pump();

      expect(controller.text, 'https://demo.moonfin.org');
    });

    testWidgets('long pressing backspace clears the whole field', (
      tester,
    ) async {
      final controller = KeyboardController()
        ..setText('a long server address')
        ..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();

      await tester.longPress(find.byIcon(Icons.backspace_outlined));
      await tester.pump();

      expect(controller.text, '');
    });

    testWidgets('numeric purpose gets the large number pad', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(controller, purpose: InputPurpose.numeric),
      );
      await tester.pump();

      expect(find.text('5'), findsOneWidget);
      expect(find.text('q'), findsNothing);
      expect(find.text('space'), findsNothing);

      await tester.tap(find.text('8'));
      await tester.tap(find.text('0'));
      await tester.tap(find.text('9'));
      await tester.tap(find.text('6'));
      await tester.pump();
      expect(controller.text, '8096');
    });

    testWidgets('French locale shows AZERTY rows', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(controller, locale: const Locale('fr')),
      );
      await tester.pumpAndSettle();

      // AZERTY starts its top row with a and z where QWERTY has q and w.
      final aCenter = tester.getCenter(find.text('a'));
      final qCenter = tester.getCenter(find.text('q'));
      expect(aCenter.dy < qCenter.dy, isTrue);
      expect(find.text('m'), findsOneWidget);
    });

    testWidgets('username field offers remembered names as chips', (
      tester,
    ) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(
          controller,
          purpose: InputPurpose.username,
          recents: const ['Alice', 'Bob'],
        ),
      );
      await tester.pump();

      expect(find.text('Alice'), findsOneWidget);
      await tester.tap(find.text('Alice'));
      await tester.pump();

      expect(controller.text, 'Alice');
      expect(controller.isVisible, isFalse);
    });

    testWidgets('url field lists recent servers before the static helpers', (
      tester,
    ) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(
          controller,
          purpose: InputPurpose.url,
          recents: const ['https://demo.moonfin.org:8096'],
        ),
      );
      await tester.pump();

      expect(find.text('https://demo.moonfin.org:8096'), findsOneWidget);
      await tester.tap(find.text('https://demo.moonfin.org:8096'));
      await tester.pump();

      // A recent address replaces the text but keeps the keyboard open for
      // edits, unlike a submit chip.
      expect(controller.text, 'https://demo.moonfin.org:8096');
      expect(controller.isVisible, isTrue);
    });
  });

  group('Key grid', () {
    test('every row is twelve cells in each arrangement', () {
      for (final variant in KeyboardLayoutVariant.values) {
        for (final shifted in [false, true]) {
          final rows = KeyboardLayouts.letterRows(variant, shifted: shifted);
          expect(rows.map((row) => row.length), everyElement(12));
          expect(rows[2].sublist(9, 11), ['.', '@']);
        }
      }
      expect(
        KeyboardLayouts.numericRows.map((row) => row.length),
        everyElement(12),
      );
      expect(
        KeyboardLayouts.letterRows(
          KeyboardLayoutVariant.qwerty,
          shifted: true,
        )[1][10],
        '"',
      );
    });

    testWidgets('spanning keys take one press to cross', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();

      Future<void> press(List<LogicalKeyboardKey> keys) async {
        for (final key in keys) {
          await tester.sendKeyEvent(key);
          await tester.pump();
        }
      }

      const right = LogicalKeyboardKey.arrowRight;
      const left = LogicalKeyboardKey.arrowLeft;
      const up = LogicalKeyboardKey.arrowUp;
      const down = LogicalKeyboardKey.arrowDown;
      const ok = LogicalKeyboardKey.enter;

      // Focus starts on q, one step right of the rail.
      await press([ok]);
      expect(controller.text, 'q');

      // Three rows down is space, and up returns to the column it came from.
      await press([down, down, down, ok]);
      expect(controller.text, 'q ');
      await press([up, ok]);
      expect(controller.text, 'q z');

      // Left past the rail wraps to Done, and up from Done is Delete.
      await press([left, left, up, ok]);
      expect(controller.text, 'q ');

      // Right from the action column wraps to the rail, where ABC turns on
      // caps and keeps focus.
      await press([right, ok, right, ok]);
      expect(controller.text, 'q A');

      // Right off space skips its other cells, and Done spans two rows.
      await press([down, down, right, right, right, up, ok]);
      expect(controller.text, 'q ');
      await press([down, down, ok]);
      expect(controller.isVisible, isFalse);
    });

    testWidgets('the 123 rail key swaps in the symbols', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();

      for (final key in [
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.enter,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
      }
      expect(controller.text, '-');
    });

    testWidgets('echo shows a ghost of the matching suggestion', (
      tester,
    ) async {
      final controller = KeyboardController()
        ..setText('ali')
        ..show();
      await tester.pumpWidget(
        _keyboardApp(
          controller,
          purpose: InputPurpose.username,
          recents: const ['Alice'],
        ),
      );
      await tester.pump();

      final echo = tester
          .widgetList<RichText>(find.byType(RichText))
          .firstWhere((text) => text.text.toPlainText().startsWith('ali'));
      expect(echo.text.toPlainText(), contains('ce'));
    });

    testWidgets('a helper that gets added on leaves no ghost', (tester) async {
      final controller = KeyboardController()
        ..setText('ht')
        ..show();
      await tester.pumpWidget(
        _keyboardApp(controller, purpose: InputPurpose.url),
      );
      await tester.pump();

      final echo = tester
          .widgetList<RichText>(find.byType(RichText))
          .firstWhere(
            (text) => text.text.toPlainText().startsWith('ht\u{FFFC}'),
          );
      expect(echo.text.toPlainText(), 'ht\u{FFFC}');
    });

    test('the bottom row is twelve cells whatever the field offers', () {
      expect(KeyboardLayouts.bottomRow([]), [
        'PASTE',
        for (var i = 0; i < 8; i++) 'SPACE',
        'CURSORL',
        'CURSORR',
        'DONE',
      ]);
      expect(KeyboardLayouts.bottomRow(['PHONE']), [
        'PHONE',
        for (var i = 0; i < 7; i++) 'SPACE',
        'PASTE',
        'CURSORL',
        'CURSORR',
        'DONE',
      ]);
      expect(KeyboardLayouts.bottomRow(['LANG', 'PHONE', 'MIC']), [
        'LANG',
        for (var i = 0; i < 5; i++) 'SPACE',
        'PHONE',
        'MIC',
        'PASTE',
        'CURSORL',
        'CURSORR',
        'DONE',
      ]);
    });

    testWidgets('a full bottom row takes one press for each key', (
      tester,
    ) async {
      _offerEverything();
      final controller = KeyboardController()
        ..setText('ab')
        ..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();

      // Down from q is space. One press right leaves it, then the phone, the
      // microphone and paste come before the caret keys.
      await _press(tester, [_down, _down, _down, _ok]);
      expect(controller.text, 'ab ');
      await _press(tester, [_right, _right, _right, _right, _ok]);
      expect(controller.cursor, 2);
      await _press(tester, [_right, _ok]);
      expect(controller.cursor, 3);

      // Back over them all, past space, is the language key, then Done.
      await _press(tester, [_left, _left, _left, _left, _left, _left, _ok]);
      expect(_languageIsChinese(tester), isTrue);
      await _press(tester, [_left, _ok]);
      expect(controller.isVisible, isFalse);
    });

    testWidgets('labels space and the search key with words', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(controller, purpose: InputPurpose.search),
      );
      await tester.pump();

      expect(find.text('Search'), findsOneWidget);
      await tester.tap(find.text('a'));
      await tester.tap(find.text('space'));
      await tester.pump();
      expect(controller.text, 'a ');
    });
  });

  group('Accents', () {
    testWidgets('holding OK opens them and Back closes only them', (
      tester,
    ) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();

      await _press(tester, [_right, _right]);
      await _hold(tester);
      expect(find.text('é'), findsOneWidget);
      await _press(tester, [_escape]);
      expect(find.text('é'), findsNothing);
      expect(controller.isVisible, isTrue);

      await _hold(tester);
      await _press(tester, [_right, _right, _ok]);
      expect(controller.text, 'é');
      expect(find.text('é'), findsNothing);
    });
  });

  group('Holding OK', () {
    testWidgets('repeats Delete and the caret keys', (tester) async {
      final controller = KeyboardController()
        ..setText('abcdef')
        ..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();
      await _press(tester, [_left, _left]);
      await _hold(tester, repeats: 2);
      expect(controller.text, 'abc');

      // Done is below Delete, and two presses left of it is the left caret key.
      await _press(tester, [_down, _down, _down, _left, _left]);
      await _hold(tester, repeats: 1);
      expect((controller.text, controller.cursor), ('abc', 1));
    });

    testWidgets('on a mode key switches once', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();
      await _press(tester, [_left, _down]);
      await _hold(tester, repeats: 3);
      expect(find.text('Q'), findsOneWidget);
      expect(controller.text, '');
    });

    testWidgets('to pick an accent types it once', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();
      await _press(tester, [_right, _right]);
      await _hold(tester, repeats: 3);
      await _press(tester, [_right]);
      await _hold(tester, repeats: 3);
      expect(controller.text, 'è');
      expect(find.text('é'), findsNothing);
    });

    testWidgets('to close the phone page does nothing to the keys', (
      tester,
    ) async {
      _offerPhone();
      final controller = KeyboardController()
        ..setText('abc')
        ..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();
      await _press(tester, [_left, _down, _down, _down]);
      await _hold(tester, repeats: 3);
      expect(find.text('q'), findsNothing);
      await _hold(tester, repeats: 3);
      expect(find.text('q'), findsOneWidget);
      expect(controller.text, 'abc');
    });

    testWidgets('and moving on types the key it went down on', (tester) async {
      final controller = KeyboardController()
        ..setText('abc')
        ..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();
      await _press(tester, [_right, _right]);
      await tester.sendKeyDownEvent(_ok);
      await _press(tester, [_right]);
      await tester.sendKeyRepeatEvent(_ok);
      await tester.sendKeyUpEvent(_ok);
      await tester.pump();
      expect(controller.text, 'abce');
    });
  });

  group('Keys each field offers', () {
    final language = find.textContaining('中', findRichText: true);
    final phone = find.byIcon(Icons.qr_code_2_rounded);
    final microphone = find.byIcon(Icons.mic_none_rounded);

    Future<List<bool>> offered(
      WidgetTester tester,
      InputPurpose purpose, {
      bool obscureText = false,
    }) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(controller, purpose: purpose, obscureText: obscureText),
      );
      await tester.pump();
      return [
        for (final key in [language, phone, microphone]) tester.any(key),
      ];
    }

    const expected = {
      InputPurpose.text: [true, true, true],
      InputPurpose.search: [true, true, true],
      InputPurpose.username: [true, true, false],
      InputPurpose.url: [false, true, false],
      InputPurpose.email: [false, true, false],
      InputPurpose.password: [false, false, false],
      InputPurpose.numeric: [false, false, false],
    };
    for (final MapEntry(key: purpose, value: keys) in expected.entries) {
      testWidgets(purpose.name, (tester) async {
        _offerEverything();
        expect(await offered(tester, purpose), keys);
      });
    }

    testWidgets('hidden text counts as a password', (tester) async {
      _offerEverything();
      expect(await offered(tester, InputPurpose.text, obscureText: true), [
        false,
        false,
        false,
      ]);
    });

    testWidgets('none without the app supplying them', (tester) async {
      expect(await offered(tester, InputPurpose.text), [false, false, false]);
    });
  });

  group('Chinese', () {
    late _FakeComposer composer;

    setUp(() => CustomKeyboard.composer = composer = _FakeComposer());

    Future<KeyboardController> pumpChinese(
      WidgetTester tester, {
      String text = '',
      InputPurpose purpose = InputPurpose.text,
      List<String> recents = const [],
    }) async {
      final controller = KeyboardController()
        ..setText(text)
        ..show();
      await tester.pumpWidget(
        _keyboardApp(
          controller,
          locale: const Locale('zh'),
          purpose: purpose,
          recents: recents,
        ),
      );
      await tester.pumpAndSettle();
      return controller;
    }

    Future<void> tapKeys(WidgetTester tester, String keys) async {
      for (final key in keys.split('')) {
        await tester.tap(find.text(key));
        await tester.pump();
      }
    }

    testWidgets('letters wait above the keys until a candidate is picked', (
      tester,
    ) async {
      final controller = await pumpChinese(tester, text: '看');
      await tapKeys(tester, 'nihao');
      expect(controller.text, '看');
      expect(_echo(tester), "看ni'hao\u{FFFC}");
      expect(find.text('你好', findRichText: true), findsOneWidget);

      // Up from the top row is the first candidate.
      await _press(tester, [_up, _right, _ok]);
      expect(controller.text, '看拟好');
      expect(composer.isComposing, isFalse);

      // Focus drops back to the keys, on the o it left.
      await _press(tester, [_ok]);
      expect(_echo(tester), '看拟好o\u{FFFC}');
    });

    testWidgets('a word at a time keeps focus on the candidates', (
      tester,
    ) async {
      final controller = await pumpChinese(tester);
      await tapKeys(tester, 'nihao');

      await _press(tester, [_up, _right, _right, _ok]);
      expect(controller.text, '');
      expect(_echo(tester), '你hao\u{FFFC}');

      await _press(tester, [_ok]);
      expect(controller.text, '你好');
    });

    testWidgets('holding OK on a candidate only picks it', (tester) async {
      final controller = await pumpChinese(tester, text: 'abcdef');
      await tapKeys(tester, 'nihaoo');
      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pump();

      // One word leaves focus on the candidates, the last drops it on Delete.
      await _press(tester, [_up, _right, _right]);
      await _hold(tester, repeats: 3);
      expect(_echo(tester), 'abcdef你hao\u{FFFC}');
      await _hold(tester, repeats: 3);
      expect(controller.text, 'abcdef你好');

      // The next press is Delete's own.
      await _hold(tester, repeats: 1);
      expect(controller.text, 'abcdef');
    });

    testWidgets('candidates stop at their ends and scroll into view', (
      tester,
    ) async {
      final controller = await pumpChinese(tester);
      await tapKeys(tester, 'yi');
      final last = find.text('义29', findRichText: true);
      final strip = tester.getRect(find.byType(SingleChildScrollView));
      expect(tester.getRect(last).left, greaterThan(strip.right));

      await _press(tester, [_up, _left]);
      await _press(tester, List.filled(40, _right));
      await tester.pumpAndSettle();
      expect(tester.getRect(last).right, lessThanOrEqualTo(strip.right));

      await _press(tester, [_ok]);
      expect(controller.text, '义29');
    });

    testWidgets('space picks the first candidate, then types a space', (
      tester,
    ) async {
      final controller = await pumpChinese(tester);
      await tapKeys(tester, 'nihao');
      await tester.tap(find.text('space'));
      await tester.pump();
      expect(controller.text, '你好');
      await tester.tap(find.text('space'));
      await tester.pump();
      expect(controller.text, '你好 ');
    });

    testWidgets('a space from a real keyboard picks too', (tester) async {
      final controller = await pumpChinese(tester);
      await tapKeys(tester, 'nihao');
      await tester.sendKeyEvent(LogicalKeyboardKey.space, character: ' ');
      await tester.pump();
      expect(controller.text, '你好');
    });

    testWidgets('Done picks the first candidate before it closes', (
      tester,
    ) async {
      final controller = await pumpChinese(tester);
      await tapKeys(tester, 'nihao');
      await tester.tap(find.text('Done'));
      await tester.pump();
      expect(controller.text, '你好');
      expect(controller.isVisible, isTrue);
      await tester.tap(find.text('Done'));
      await tester.pump();
      expect(controller.isVisible, isFalse);
    });

    for (final key in ['space', 'Done']) {
      testWidgets('$key types letters that spell nothing as they are', (
        tester,
      ) async {
        final controller = await pumpChinese(tester);
        await tapKeys(tester, 'vip');
        await tester.tap(find.text(key));
        await tester.pump();
        expect(controller.text, 'vip');
        expect(composer.isComposing, isFalse);
        expect(controller.isVisible, isTrue);
      });
    }

    testWidgets('Delete takes back letters before text', (tester) async {
      final controller = await pumpChinese(tester, text: '看');
      await tapKeys(tester, 'ni');
      final delete = find.byIcon(Icons.backspace_outlined);
      await tester.tap(delete);
      await tester.pump();
      expect(_echo(tester), '看n\u{FFFC}');
      await tester.tap(delete);
      await tester.pump();
      expect(controller.text, '看');
      await tester.tap(delete);
      await tester.pump();
      expect(controller.text, '');
    });

    testWidgets('holding Delete clears the letters and the text', (
      tester,
    ) async {
      final controller = await pumpChinese(tester, text: '看');
      await tapKeys(tester, 'ni');
      await tester.longPress(find.byIcon(Icons.backspace_outlined));
      await tester.pump();
      expect(controller.text, '');
      expect(composer.isComposing, isFalse);
    });

    testWidgets('capitals, digits and marks end the letters', (tester) async {
      final controller = await pumpChinese(tester);
      await tapKeys(tester, 'ni');
      await tester.tap(find.text('ABC'));
      await tester.pump();
      expect(composer.isComposing, isTrue);
      await tapKeys(tester, 'H');
      expect(controller.text, 'niH');

      await tester.tap(find.text('abc'));
      await tester.pump();
      await tapKeys(tester, 'ni');
      await tester.tap(find.text('123'));
      await tester.pump();
      await tapKeys(tester, '7');
      expect(controller.text, 'niHni7');

      await tester.tap(find.text('abc'));
      await tester.pump();
      await tapKeys(tester, 'ni.');
      expect(controller.text, 'niHni7ni.');
    });

    testWidgets('the caret keys and paste end the letters first', (
      tester,
    ) async {
      _mockClipboard(tester, '好');
      final controller = await pumpChinese(tester);
      await tapKeys(tester, 'ni');
      await tester.tap(find.byIcon(Icons.chevron_left_rounded));
      await tester.pump();
      expect((controller.text, controller.cursor), ('ni', 1));

      await tapKeys(tester, 'a');
      await tester.tap(find.byIcon(Icons.content_paste_rounded));
      await tester.pump();
      expect((controller.text, controller.cursor), ('na好i', 3));
    });

    testWidgets('an accent goes in after the letters', (tester) async {
      final controller = await pumpChinese(tester);
      await tapKeys(tester, 'ni');
      await tester.longPress(find.text('e'));
      await tester.pump();
      // The first OK is taken for the release of the press that opened them.
      await _press(tester, [_right, _right, _ok, _ok]);
      expect(controller.text, 'nié');
    });

    testWidgets('Back drops the letters, then closes', (tester) async {
      final controller = await pumpChinese(tester, text: '看');
      await tapKeys(tester, 'ni');
      await _press(tester, [_escape]);
      expect(composer.isComposing, isFalse);
      expect(controller.text, '看');
      expect(controller.isVisible, isTrue);
      await _press(tester, [_escape]);
      expect(controller.isVisible, isFalse);
    });

    testWidgets('one Back drops only the letters beside the app handler', (
      tester,
    ) async {
      final controller = await pumpChinese(tester);
      _addAppBackHandler(controller);
      await tapKeys(tester, 'ni');
      await _press(tester, [_escape]);
      expect(composer.isComposing, isFalse);
      expect(controller.isVisible, isTrue);
      await _press(tester, [_escape]);
      expect(controller.isVisible, isFalse);
    });

    testWidgets('a tap outside keeps the letters as typed', (tester) async {
      final controller = await pumpChinese(tester);
      final submitted = <String>[];
      controller.onKeyboardClosed = (submit) {
        if (submit) submitted.add(controller.text);
      };
      await tapKeys(tester, 'nihao');
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      expect(submitted, ['nihao']);
      expect(composer.isComposing, isFalse);
    });

    testWidgets('closing or removing the keyboard resets the composer', (
      tester,
    ) async {
      final controller = await pumpChinese(tester);
      await tapKeys(tester, 'ni');
      controller.hide(false);
      expect(composer.isComposing, isFalse);

      controller.show();
      await tester.pump();
      await tapKeys(tester, 'ni');
      await tester.pumpWidget(const SizedBox());
      expect(composer.isComposing, isFalse);
      expect(controller.text, '');
    });

    testWidgets('candidates take the place of suggestions', (tester) async {
      final controller = await pumpChinese(
        tester,
        purpose: InputPurpose.search,
        recents: const ['Dune'],
      );
      final recent = find.text('Dune', findRichText: true);
      expect(recent, findsOneWidget);
      await tapKeys(tester, 'nihao');
      expect(recent, findsNothing);
      await tester.tap(find.text('你好', findRichText: true));
      await tester.pump();
      expect(controller.text, '你好');
      expect(controller.isVisible, isTrue);
    });

    testWidgets('the language key switches and the next field remembers', (
      tester,
    ) async {
      final controller = await pumpChinese(tester);
      expect(_languageIsChinese(tester), isTrue);
      await tapKeys(tester, 'ni');
      await tester.tap(_languageKey);
      await tester.pump();
      expect(controller.text, 'ni');
      expect(_languageIsChinese(tester), isFalse);
      await tapKeys(tester, 'a');
      expect(controller.text, 'nia');

      await tester.pumpWidget(const SizedBox());
      final next = await pumpChinese(tester);
      expect(_languageIsChinese(tester), isFalse);
      await tester.tap(_languageKey);
      await tester.pump();
      await tapKeys(tester, 'ni');
      expect(next.text, '');

      await tester.pumpWidget(const SizedBox());
      await pumpChinese(tester);
      expect(_languageIsChinese(tester), isTrue);
    });

    testWidgets('a username starts in English', (tester) async {
      final controller = await pumpChinese(
        tester,
        purpose: InputPurpose.username,
      );
      expect(_languageIsChinese(tester), isFalse);
      await tapKeys(tester, 'a');
      expect(controller.text, 'a');
      await tester.tap(_languageKey);
      await tester.pump();
      await tapKeys(tester, 'ni');
      expect(controller.text, 'a');
    });

    testWidgets('an app in another language starts in English', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(controller, locale: const Locale('en')),
      );
      await tester.pump();
      expect(_languageIsChinese(tester), isFalse);
    });
  });

  testWidgets('a preview going away leaves the open keyboard its inputs', (
    tester,
  ) async {
    final composer = CustomKeyboard.composer = _FakeComposer();
    final voice = CustomKeyboard.voice = _FakeVoice();
    final used = KeyboardController()..show();
    final preview = KeyboardController()..show();
    Widget app({required bool showPreview}) => MaterialApp(
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Column(
        children: [
          Expanded(
            child: CustomKeyboard(
              keyboardController: used,
              focusNode: FocusNode(),
            ),
          ),
          if (showPreview)
            Expanded(
              child: CustomKeyboard(
                keyboardController: preview,
                focusNode: FocusNode(),
              ),
            ),
        ],
      ),
    );
    await tester.pumpWidget(app(showPreview: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.mic_none_rounded).first);
    await tester.pump();
    await tester.tap(find.text('n').first);
    await tester.pump();

    preview.setText('sample');
    await tester.pumpWidget(app(showPreview: false));
    expect(composer.composing, 'n');
    expect(voice.isListening, isTrue);

    used.hide(false);
    expect(composer.isComposing, isFalse);
    expect(voice.isListening, isFalse);
  });

  group('Phone', () {
    late _FakePhone phone;

    setUp(() => CustomKeyboard.phone = phone = _FakePhone());

    final phoneKey = find.byIcon(Icons.qr_code_2_rounded);
    final page = find.byType(_FakePhonePage);

    testWidgets('fills the field and submits it, with or without its page', (
      tester,
    ) async {
      for (final showPage in [true, false]) {
        final controller = KeyboardController()
          ..setText('du')
          ..show();
        final submitted = <String>[];
        controller.onKeyboardClosed = (submit) {
          if (submit) submitted.add(controller.text);
        };
        await tester.pumpWidget(_keyboardApp(controller));
        await tester.pump();
        final opening = phone.openings.last;
        if (showPage) {
          await tester.tap(phoneKey);
          await tester.pump();
          expect(page, findsOneWidget);
          expect(find.text('q'), findsNothing);
        }
        expect(opening.readText(), 'du');

        opening.onText('沙丘');
        await tester.pump();
        expect((controller.text, controller.cursor), ('沙丘', 2));
        expect(opening.readText(), '沙丘');
        if (!showPage) expect(_echo(tester), '沙丘\u{FFFC}');

        opening.onSubmit();
        await tester.pump();
        expect(submitted, ['沙丘']);
        expect(page, findsNothing);
        expect(phone.isOpen, isFalse);

        // Anything still on its way is too late.
        opening
          ..onText('late')
          ..onSubmit();
        expect(controller.text, '沙丘');
        expect(submitted, hasLength(1));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a picture of a keyboard never opens it', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CustomKeyboard(
            keyboardController: KeyboardController()..show(),
            focusNode: FocusNode(),
            isPreview: true,
          ),
        ),
      );
      expect(phoneKey, findsOneWidget);
      expect(phone.log, isEmpty);
    });

    testWidgets('its page covers the whole screen', (tester) async {
      await tester.pumpWidget(_keyboardApp(KeyboardController()..show()));
      await tester.tap(phoneKey);
      await tester.pump();
      expect(tester.getSize(page), tester.getSize(find.byType(Scaffold)));
    });

    testWidgets('opens once each time the keyboard shows', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pumpWidget(_keyboardApp(controller, recents: ['Dune']));
      await tester.tap(find.text('a'));
      await tester.pump();
      await tester.tap(phoneKey);
      await tester.pump();
      expect(phone.log, ['open']);

      controller.hide(true);
      await tester.pump();
      expect(phone.log, ['open', 'close']);

      controller.show();
      await tester.pump();
      expect(phone.log, ['open', 'close', 'open']);
      expect(page, findsNothing);

      await tester.pumpWidget(const SizedBox());
      expect(phone.log, ['open', 'close', 'open', 'close']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Done and Back both close it', (tester) async {
      for (final close in <Future<void> Function()>[
        () => tester.tap(find.text('Done')),
        () => _press(tester, [_escape]),
      ]) {
        final controller = KeyboardController()..show();
        await tester.pumpWidget(_keyboardApp(controller));
        await tester.pump();
        expect(phone.isOpen, isTrue);
        await close();
        expect(phone.isOpen, isFalse);
        await tester.pumpWidget(const SizedBox());
      }
      expect(phone.log, ['open', 'close', 'open', 'close']);
    });

    testWidgets('never opens for a password or the number pad', (tester) async {
      for (final (purpose, obscured) in [
        (InputPurpose.password, false),
        (InputPurpose.text, true),
        (InputPurpose.numeric, false),
      ]) {
        final controller = KeyboardController()..show();
        await tester.pumpWidget(
          _keyboardApp(controller, purpose: purpose, obscureText: obscured),
        );
        await tester.pump();
        controller.setText('1234');
        await tester.pump();
        expect(phoneKey, findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
      expect(phone.log, isEmpty);
    });

    testWidgets('closes when the field turns into a password', (tester) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.tap(phoneKey);
      await tester.pump();
      await tester.pumpWidget(_keyboardApp(controller, obscureText: true));
      expect(phone.log, ['open', 'close']);
      expect(page, findsNothing);
      phone.openings.single.onText('late');
      expect(controller.text, '');
      expect(tester.takeException(), isNull);
    });

    testWidgets('an older keyboard closing leaves it to the newer one', (
      tester,
    ) async {
      final first = KeyboardController()..show();
      final second = KeyboardController();
      Widget app({required bool showFirst}) => MaterialApp(
        home: Column(
          children: [
            if (showFirst)
              Expanded(
                key: const ValueKey(1),
                child: CustomKeyboard(
                  keyboardController: first,
                  focusNode: FocusNode(),
                ),
              ),
            Expanded(
              key: const ValueKey(2),
              child: CustomKeyboard(
                keyboardController: second,
                focusNode: FocusNode(),
              ),
            ),
          ],
        ),
      );
      await tester.pumpWidget(app(showFirst: true));
      second.show();
      await tester.pump();
      expect(phone.log, ['open', 'close', 'open']);

      // Still on screen, but the phone is typing somewhere else now.
      phone.openings.first.onText('old');
      first.setText('typed');
      await tester.pump();
      expect(first.text, 'typed');
      await tester.pumpWidget(app(showFirst: false));
      expect(phone.log, ['open', 'close', 'open']);

      phone.openings.last.onText('new');
      expect(second.text, 'new');
      second.hide(false);
      expect(phone.isOpen, isFalse);
    });

    testWidgets('its text replaces pinyin still being composed', (
      tester,
    ) async {
      final composer = CustomKeyboard.composer = _FakeComposer();
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(controller, locale: const Locale('zh')),
      );
      await tester.pumpAndSettle();
      for (final letter in 'nihao'.split('')) {
        await tester.tap(find.text(letter));
        await tester.pump();
      }
      expect(find.text('你好'), findsOneWidget);

      phone.openings.single.onText('沙丘');
      await tester.pump();
      expect(composer.isComposing, isFalse);
      expect(find.text('你好'), findsNothing);
      expect(controller.text, '沙丘');
      expect(_echo(tester), '沙丘\u{FFFC}');

      await tester.tap(find.text('Done'));
      expect(controller.text, '沙丘');
    });

    testWidgets('stays the same page while suggestions come and go', (
      tester,
    ) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(
          controller,
          purpose: InputPurpose.search,
          recents: const ['Dune'],
        ),
      );
      await tester.pump();
      await tester.tap(phoneKey);
      await tester.pump();
      final state = tester.state(page);
      for (final text in ['x', '', 'y']) {
        phone.openings.single.onText(text);
        await tester.pump();
      }
      expect(controller.text, 'y');
      expect(tester.state(page), same(state));
    });

    testWidgets('letters being typed reach the phone', (tester) async {
      CustomKeyboard.composer = _FakeComposer();
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(controller, locale: const Locale('zh')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('n'));
      await tester.pump();
      await tester.tap(phoneKey);
      await tester.pump();
      expect(phone.openings.single.readText(), 'n');
    });

    testWidgets('OK or Back returns to the keys and keeps it open', (
      tester,
    ) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();
      for (final close in [_ok, _escape]) {
        await tester.tap(phoneKey);
        await tester.pump();
        await _press(tester, [_up, _right]);
        expect(page, findsOneWidget);
        await _press(tester, [close]);
        expect(page, findsNothing);
        expect(controller.isVisible, isTrue);
        expect(phone.log, ['open']);
      }
    });

    testWidgets('one Back closes only the page beside the app handler', (
      tester,
    ) async {
      final controller = KeyboardController()..show();
      _addAppBackHandler(controller);
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();
      await tester.tap(phoneKey);
      await tester.pump();
      await _press(tester, [_escape]);
      expect(page, findsNothing);
      expect(controller.isVisible, isTrue);
      await _press(tester, [_escape]);
      expect(controller.isVisible, isFalse);
    });
  });

  group('Voice', () {
    late _FakeVoice voice;
    final microphone = find.byIcon(Icons.mic_none_rounded);
    final listening = find.byIcon(Icons.mic_rounded);

    setUp(() => CustomKeyboard.voice = voice = _FakeVoice());

    Future<KeyboardController> pumpVoice(
      WidgetTester tester, {
      String text = '',
    }) async {
      final controller = KeyboardController()
        ..setText(text)
        ..show();
      await tester.pumpWidget(_keyboardApp(controller));
      await tester.pump();
      return controller;
    }

    testWidgets('goes in at the caret, each guess replacing the last', (
      tester,
    ) async {
      final controller = await pumpVoice(tester, text: 'ab');
      controller.moveCursor(-1);
      await tester.tap(microphone);
      await tester.pump();
      expect(find.text('Listening…'), findsOneWidget);

      voice.onText('流');
      expect((controller.text, controller.cursor), ('a流b', 2));
      voice.onText('流浪地球');
      await tester.pump();
      expect((controller.text, controller.cursor), ('a流浪地球b', 5));

      // The last words can come in after the key stops it.
      await tester.tap(listening);
      await tester.pump();
      expect(voice.isListening, isFalse);
      voice.onText('流浪地球二');
      await tester.pump();
      expect(controller.text, 'a流浪地球二b');
      expect(find.text('Listening…'), findsNothing);

      // A second go adds on.
      await tester.tap(microphone);
      await tester.pump();
      voice.onText('好');
      expect(controller.text, 'a流浪地球二好b');
    });

    testWidgets('an edit ends it and is kept', (tester) async {
      final controller = await pumpVoice(tester);
      await tester.tap(microphone);
      await tester.pump();
      voice.onText('dune');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pump();
      expect(voice.isListening, isFalse);
      voice.onText('dune two');
      expect(controller.text, 'dun');
    });

    testWidgets('an error shows until the next edit', (tester) async {
      await pumpVoice(tester);
      await tester.tap(microphone);
      await tester.pump();
      final message = 'Nothing was heard. ' * 6;
      voice.fail(message);
      await tester.pump();
      expect(find.text(message), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('a'));
      await tester.pump();
      expect(find.text(message), findsNothing);
    });

    testWidgets('an error while letters are composed stays quiet', (
      tester,
    ) async {
      CustomKeyboard.composer = _FakeComposer();
      final controller = KeyboardController()..show();
      await tester.pumpWidget(
        _keyboardApp(controller, locale: const Locale('zh')),
      );
      await tester.pump();
      await tester.tap(microphone);
      await tester.pump();
      await tester.tap(find.text('n'));
      await tester.pump();
      voice.fail('late');
      await tester.pump();
      expect(find.text('late'), findsNothing);
    });

    testWidgets('a failed recognizer leaves its key only until it closes', (
      tester,
    ) async {
      await pumpVoice(tester);
      voice.isAvailable = false;
      voice.notifyListeners();
      await tester.pump();
      expect(microphone, findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await pumpVoice(tester);
      expect(microphone, findsNothing);
    });

    testWidgets('a second press while it starts is ignored', (tester) async {
      final controller = await pumpVoice(tester);
      final started = voice.startGate = Completer<void>();
      await tester.tap(microphone);
      await tester.tap(microphone);
      expect(voice.starts, 1);
      started.complete();
      await tester.pump();
      voice.onText('dune');
      expect(controller.text, 'dune');
    });

    testWidgets('closing the keyboard stops it before the text is sent', (
      tester,
    ) async {
      final controller = await pumpVoice(tester);
      final submitted = <(String, bool)>[];
      controller.onKeyboardClosed = (_) =>
          submitted.add((controller.text, voice.isListening));
      await tester.tap(microphone);
      await tester.pump();
      voice.onText('dune');
      await tester.pump();
      await tester.tap(find.text('Done'));
      expect(submitted, [('dune', false)]);
      voice.onText('dune two');
      expect(controller.text, 'dune');
    });

    testWidgets('opening the phone page stops it', (tester) async {
      _offerPhone();
      final controller = await pumpVoice(tester);
      await tester.tap(microphone);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.qr_code_2_rounded));
      await tester.pump();
      expect(voice.isListening, isFalse);
      voice.onText('dune');
      expect(controller.text, '');
    });

    testWidgets('a keyboard closed while it starts never listens', (
      tester,
    ) async {
      final text = TextEditingController();
      addTearDown(text.dispose);
      final fieldKey = GlobalKey<CustomTVTextFieldState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomTVTextField(
              key: fieldKey,
              controller: text,
              popParentOnKeyboardClose: false,
            ),
          ),
        ),
      );
      fieldKey.currentState!.openKeyboard();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final started = voice.startGate = Completer<void>();
      await tester.tap(microphone);
      fieldKey.currentState!.closeKeyboard(submit: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(CustomKeyboard), findsNothing);

      started.complete();
      await tester.pump();
      expect(voice.starts, 1);
      expect(voice.isListening, isFalse);
      voice
        ..onText('dune')
        ..onError('late');
      expect(text.text, '');
      expect(tester.takeException(), isNull);
    });
  });
}
