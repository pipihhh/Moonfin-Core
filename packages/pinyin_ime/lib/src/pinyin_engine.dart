import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Turns the pinyin being typed into candidates, and remembers the picks so
/// they come up sooner next time. The native decoder is a single global one,
/// so an app opens one of these.
class PinyinEngine {
  PinyinEngine._(DynamicLibrary library)
    : _open = library
          .lookupFunction<
            Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
            int Function(Pointer<Utf8>, Pointer<Utf8>)
          >('pinyin_open'),
      _search = library
          .lookupFunction<
            Int32 Function(Pointer<Utf8>, Int32),
            int Function(Pointer<Utf8>, int)
          >('pinyin_search'),
      _choose = library
          .lookupFunction<Int32 Function(Int32), int Function(int)>(
            'pinyin_choose',
          ),
      _undoChoice = library.lookupFunction<Int32 Function(), int Function()>(
        'pinyin_undo_choice',
      ),
      _candidate = library
          .lookupFunction<
            Int32 Function(Int32, Pointer<Uint16>, Int32),
            int Function(int, Pointer<Uint16>, int)
          >('pinyin_candidate'),
      _fixedLength = library.lookupFunction<Int32 Function(), int Function()>(
        'pinyin_fixed_length',
      ),
      _syllableStart = library
          .lookupFunction<Int32 Function(Int32), int Function(int)>(
            'pinyin_syllable_start',
          ),
      _resetSearch = library.lookupFunction<Void Function(), void Function()>(
        'pinyin_reset',
      ),
      _flush = library.lookupFunction<Void Function(), void Function()>(
        'pinyin_flush',
      );

  static const _dictionaryAsset = 'packages/pinyin_ime/assets/dict_pinyin.dat';

  /// The decoder takes 40 letters at most.
  static const maxLetters = 39;

  /// Enough to look through with a remote. A lone letter has over a thousand.
  static const maxCandidates = 60;

  static const _bufferLength = 64;

  final int Function(Pointer<Utf8>, Pointer<Utf8>) _open;
  final int Function(Pointer<Utf8>, int) _search;
  final int Function(int) _choose;
  final int Function() _undoChoice;
  final int Function(int, Pointer<Uint16>, int) _candidate;
  final int Function() _fixedLength;
  final int Function(int) _syllableStart;
  final void Function() _resetSearch;
  final void Function() _flush;

  final Pointer<Uint16> _buffer = calloc<Uint16>(_bufferLength);

  String _letters = '';
  int _choices = 0;
  String _composing = '';
  List<String> _candidates = const [];

  /// Null where there's no native library, or when the dictionary can't be
  /// read, so the keyboard goes without Chinese rather than failing.
  static Future<PinyinEngine?> open() async {
    if (!Platform.isAndroid) return null;
    try {
      final directory = await getApplicationSupportDirectory();
      final dictionary = File('${directory.path}/pinyin/dict_pinyin.dat');
      final data = await rootBundle.load(_dictionaryAsset);
      // The decoder reads from a real file, which an asset inside an APK isn't.
      if (!await dictionary.exists() ||
          await dictionary.length() != data.lengthInBytes) {
        await dictionary.create(recursive: true);
        await dictionary.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
      return openWith(
        DynamicLibrary.open('libpinyin_ime.so'),
        dictionary: dictionary.path,
        learned: '${directory.path}/pinyin/learned.dat',
      );
    } catch (error) {
      debugPrint('[Pinyin] engine unavailable: $error');
      return null;
    }
  }

  /// [learned] is where the picks are remembered. It's made when missing.
  @visibleForTesting
  static PinyinEngine? openWith(
    DynamicLibrary library, {
    required String dictionary,
    required String learned,
  }) {
    final engine = PinyinEngine._(library);
    return using((arena) {
      final opened = engine._open(
        dictionary.toNativeUtf8(allocator: arena),
        learned.toNativeUtf8(allocator: arena),
      );
      return opened == 0 ? null : engine;
    });
  }

  bool get isComposing => _letters.isNotEmpty;

  /// What's been picked so far followed by the pinyin still to convert, split
  /// into syllables.
  String get composing => _composing;

  /// What the next pick can be, most likely first.
  List<String> get candidates => _candidates;

  /// Adds a letter, or the apostrophe that splits syllables such as xi'an.
  /// False when it can't be added, so the caller types it as it is.
  bool type(String letter) {
    final apostrophe = letter == "'";
    if (!apostrophe && !RegExp(r'^[a-z]$').hasMatch(letter)) return false;
    if (apostrophe && (_letters.isEmpty || _letters.endsWith("'"))) {
      return _letters.isNotEmpty;
    }
    // Full, so the letter is swallowed rather than landing after the pinyin.
    if (_letters.length >= maxLetters) return true;
    _letters += letter;
    _decode();
    return true;
  }

  /// Takes back the last pick, or the last letter when nothing is picked.
  void backspace() {
    if (_letters.isEmpty) return;
    if (_choices > 0) {
      _choices--;
      _readCandidates(_undoChoice());
      return;
    }
    _letters = _letters.substring(0, _letters.length - 1);
    _decode();
  }

  /// Picks a candidate. Returns the finished text once nothing is left to
  /// convert, null while there is. Letters the decoder can't convert, such as
  /// the v of niv, end the text as they are.
  String? choose(int index) {
    if (index < 0 || index >= _candidates.length) return null;
    final count = _choose(index);
    _choices++;
    final sentence = _read(0);
    if (_fixedLength() >= sentence.length) {
      final rest = _letters.substring(_syllableStart(_fixedLength()));
      _flush();
      reset();
      return sentence + rest.replaceAll("'", '');
    }
    _readCandidates(count);
    return null;
  }

  void reset() {
    _letters = '';
    _choices = 0;
    _composing = '';
    _candidates = const [];
    _resetSearch();
  }

  void _decode() {
    if (_letters.isEmpty) {
      reset();
      return;
    }
    final count = using((arena) {
      final spelling = _letters.toNativeUtf8(allocator: arena);
      return _search(spelling, spelling.length);
    });
    _readCandidates(count);
  }

  void _readCandidates(int count) {
    final fixed = _fixedLength();
    final sentence = _read(0);
    _candidates = [
      for (var i = 0; i < math.min(count, maxCandidates); i++)
        // The first is always the whole sentence, picks included.
        if (i == 0) sentence.substring(math.min(fixed, sentence.length))
        else _read(i),
    ].where((candidate) => candidate.isNotEmpty).toList(growable: false);
    _composing = sentence.substring(0, math.min(fixed, sentence.length)) +
        _spelling(from: fixed);
  }

  String _spelling({required int from}) {
    final parts = <String>[];
    var start = _syllableStart(from);
    if (start < 0) return _letters;
    for (var i = from + 1; ; i++) {
      final end = _syllableStart(i);
      if (end < 0) break;
      parts.add(_letters.substring(start, end).replaceAll("'", ''));
      start = end;
    }
    // Letters past what the decoder could make sense of.
    final rest = _letters.substring(start);
    if (rest.isNotEmpty) parts.add(rest);
    return parts.join("'");
  }

  String _read(int index) {
    final length = _candidate(index, _buffer, _bufferLength);
    return String.fromCharCodes(_buffer.asTypedList(length));
  }
}
