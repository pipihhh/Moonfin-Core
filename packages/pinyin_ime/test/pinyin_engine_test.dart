@TestOn('mac-os || linux')
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pinyin_ime/src/pinyin_engine.dart';

/// Builds the engine for this machine and runs the real dictionary through it.
void main() {
  late Directory directory;
  late PinyinEngine engine;

  setUpAll(() {
    directory = Directory.systemTemp.createTempSync('pinyin_ime_test');
    final library = '${directory.path}/libpinyin_ime.so';
    final build = Process.runSync('c++', [
      '-std=c++17',
      '-w',
      '-O1',
      // The engine's asserts stay on, so a broken assumption fails the tests.
      '-UNDEBUG',
      '-shared',
      '-fPIC',
      '-o',
      library,
      'src/pinyin_ime.cpp',
      for (final file in Directory('src/engine').listSync())
        if (file.path.endsWith('.cpp')) file.path,
    ]);
    expect(build.exitCode, 0, reason: '${build.stderr}');
    engine = PinyinEngine.openWith(
      DynamicLibrary.open(library),
      dictionary: 'assets/dict_pinyin.dat',
      learned: '${directory.path}/learned.dat',
    )!;
  });

  tearDownAll(() => directory.deleteSync(recursive: true));
  setUp(() => engine.reset());

  void type(String letters) {
    for (final letter in letters.split('')) {
      expect(engine.type(letter), isTrue);
    }
  }

  test('a whole title is the first candidate', () {
    type('liulangdiqiu');
    expect(engine.composing, "liu'lang'di'qiu");
    expect(engine.candidates.first, '流浪地球');
    expect(engine.choose(0), '流浪地球');
    expect(engine.isComposing, isFalse);
    expect(engine.candidates, isEmpty);
  });

  test('picks a word at a time, keeping what was picked', () {
    type('liulangdiqiu');
    expect(engine.choose(engine.candidates.indexOf('流浪')), isNull);
    expect(engine.composing, "流浪di'qiu");
    expect(engine.candidates.first, '地球');
    expect(engine.choose(0), '流浪地球');
  });

  test('backspace takes back a pick, then letters', () {
    type('liulangdiqiu');
    engine.choose(engine.candidates.indexOf('流浪'));
    engine.backspace();
    expect(engine.composing, "liu'lang'di'qiu");
    engine.backspace();
    expect(engine.composing, "liu'lang'di'qi");
  });

  test('typing on keeps the picks', () {
    type('liulangdi');
    engine.choose(engine.candidates.indexOf('流浪'));
    type('qiu');
    expect(engine.composing, "流浪di'qiu");
    expect(engine.candidates.first, '地球');
    engine.backspace();
    expect(engine.composing, "liu'lang'di'qiu");
  });

  test('an apostrophe splits syllables', () {
    type('xian');
    expect(engine.candidates.first, '先');
    engine.reset();
    type("xi'an");
    expect(engine.candidates.first, '西安');
    expect(engine.composing, "xi'an");
  });

  test('initials alone find words', () {
    type('zg');
    expect(engine.candidates, contains('中国'));
  });

  test('leaves everything that is not pinyin to the caller', () {
    for (final key in ['A', '1', ' ', '.', 'é', "'"]) {
      expect(engine.type(key), isFalse, reason: key);
    }
    expect(engine.isComposing, isFalse);
  });

  test('a long run of letters stops at the limit', () {
    type('a' * (PinyinEngine.maxLetters + 10));
    expect(engine.composing.replaceAll("'", ''), hasLength(39));
    expect(engine.candidates, isNotEmpty);
  });

  // Every candidate, then taking each pick back and typing on, which is where
  // the decoder has to replay letters.
  void pickEverything(String letters) {
    engine.reset();
    type(letters);
    final count = engine.candidates.length;
    for (var i = 0; i < count; i++) {
      engine.reset();
      type(letters);
      if (engine.choose(i) == null) {
        engine.backspace();
        type('a');
      }
    }
  }

  // Too many words match these initials for the engine to hold them twice over.
  test('initials that match very many words', () {
    for (final letters in ['zz', 'nss', 'cc', 'ss']) {
      engine.reset();
      type(letters);
      expect(engine.candidates, isNotEmpty, reason: letters);
      expect(
        engine.candidates.toSet(),
        hasLength(engine.candidates.length),
        reason: letters,
      );
      pickEverything(letters);
    }
  });

  test('letters that stop being decodable after a pick or its undo', () {
    pickEverything('coi');
    pickEverything('zhonganhaooxir');
    engine.reset();
    type('xlf');
    engine.choose(1);
    type('ik');
    expect(engine.isComposing, isTrue);
  });

  // After the pick "ana" splits as an'a where it was a'na, and the words
  // offered next have to follow the new split.
  test('the letters left after a pick can split differently', () {
    type('aana');
    expect(engine.choose(engine.candidates.indexOf('啊')), isNull);
    expect(engine.composing, "啊an'a");
    final sentence = engine.choose(1);
    expect(sentence, startsWith('啊'));
    expect(engine.isComposing, isFalse);
  });

  // Long runs of initials with many picks: the engine learns phrases it has no
  // decoding path to, and is then asked to pick them.
  test('random typing and picking', () {
    final random = Random(1);
    for (var run = 0; run < 300; run++) {
      engine.reset();
      for (var step = 0; step < 30; step++) {
        final roll = random.nextInt(10);
        if (roll < 6) {
          final letter = 'bcfmpsz'[random.nextInt(7)];
          for (var i = random.nextInt(12); i >= 0; i--) {
            engine.type(letter);
          }
        } else if (roll < 9 && engine.candidates.isNotEmpty) {
          engine.choose(random.nextInt(min(engine.candidates.length, 5)));
        } else {
          engine.backspace();
        }
      }
    }
  });

  test('letters that cannot be converted stay after the pick', () {
    for (final letters in ["ni'v", 'niv']) {
      engine.reset();
      type(letters);
      expect(engine.choose(engine.candidates.indexOf('你')), '你v');
      expect(engine.isComposing, isFalse);
    }
  });

  test('backspacing everything ends the composition', () {
    type('ni');
    engine
      ..backspace()
      ..backspace();
    expect(engine.isComposing, isFalse);
    expect(engine.candidates, isEmpty);
    engine.backspace();
    expect(engine.composing, isEmpty);
  });
}
