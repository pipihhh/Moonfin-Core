import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moonfin_design/moonfin_design.dart';

import 'keyboard_input.dart';

enum KeyboardType { alphabetic, numeric }

enum InputPurpose { text, search, url, email, username, password, numeric }

/// Physical letter arrangement, picked from the app locale so French and
/// German speakers get the rows their muscle memory expects.
enum KeyboardLayoutVariant { qwerty, azerty, qwertz }

/// The few words the keyboard draws. The app fills these from its
/// translations.
class KeyboardStrings {
  final String space;
  final String delete;
  final String search;
  final String done;
  final String holdForAccents;
  final String close;
  final String listening;

  const KeyboardStrings({
    this.space = 'space',
    this.delete = 'Delete',
    this.search = 'Search',
    this.done = 'Done',
    this.holdForAccents = 'hold for accents',
    this.close = 'close',
    this.listening = 'Listening…',
  });
}

typedef KeyboardSuggestionBuilder = Future<List<String>> Function(String query);

class KeyboardController extends ChangeNotifier {
  String _text = '';
  int _cursor = 0;

  String get text => _text;

  /// Caret position in code units, 0 to text.length.
  int get cursor => _cursor;

  bool _isVisible = false;

  bool get isVisible => _isVisible;

  Function(String)? onTextChanged;
  Function(bool shouldPop)? onKeyboardClosed;

  /// Set while a keyboard is open. Closes its phone page, its accents or the
  /// pinyin being typed and reports whether there was one, so Back can close
  /// that first.
  bool Function()? dismissPopup;

  void _commit() {
    notifyListeners();
    onTextChanged?.call(_text);
  }

  /// Length of the character ending at [index], so a surrogate pair is
  /// deleted and stepped over as one unit.
  int _stepBefore(int index) {
    if (index >= 2 &&
        _isLowSurrogate(_text.codeUnitAt(index - 1)) &&
        _isHighSurrogate(_text.codeUnitAt(index - 2))) {
      return 2;
    }
    return 1;
  }

  int _stepAfter(int index) {
    if (index <= _text.length - 2 &&
        _isHighSurrogate(_text.codeUnitAt(index)) &&
        _isLowSurrogate(_text.codeUnitAt(index + 1))) {
      return 2;
    }
    return 1;
  }

  static bool _isHighSurrogate(int codeUnit) =>
      codeUnit >= 0xD800 && codeUnit <= 0xDBFF;

  static bool _isLowSurrogate(int codeUnit) =>
      codeUnit >= 0xDC00 && codeUnit <= 0xDFFF;

  void addCharacter(String character) => insertText(character);

  void insertText(String value) {
    if (value.isEmpty) return;
    _text = _text.substring(0, _cursor) + value + _text.substring(_cursor);
    _cursor += value.length;
    _commit();
  }

  /// Swaps the whole text and puts the caret at [cursor].
  void setTextAt(String value, int cursor) {
    _text = value;
    _cursor = cursor.clamp(0, value.length);
    _commit();
  }

  void backspace() {
    if (_cursor == 0) return;
    final step = _stepBefore(_cursor);
    _text = _text.substring(0, _cursor - step) + _text.substring(_cursor);
    _cursor -= step;
    _commit();
  }

  void clear() {
    if (_text.isEmpty && _cursor == 0) return;
    _text = '';
    _cursor = 0;
    _commit();
  }

  void addSpace() => insertText(' ');

  void moveCursor(int direction) {
    final next = direction < 0
        ? _cursor - (_cursor > 0 ? _stepBefore(_cursor) : 0)
        : _cursor + (_cursor < _text.length ? _stepAfter(_cursor) : 0);
    if (next == _cursor) return;
    _cursor = next;
    // The text is unchanged, so listeners repaint but the field's
    // onTextChanged callback stays quiet.
    notifyListeners();
  }

  void setText(String value) {
    _text = value;
    _cursor = value.length;
    _commit();
  }

  void show() {
    _isVisible = true;
    notifyListeners();
  }

  void hide(bool shouldPop) {
    _isVisible = false;
    notifyListeners();
    onKeyboardClosed?.call(shouldPop);
  }

  void toggle() => _isVisible ? hide(true) : show();
}

class KeyboardLayouts {
  static const List<List<String>> _lowerQwerty = [
    ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
    ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l', "'"],
    ['z', 'x', 'c', 'v', 'b', 'n', 'm', ','],
  ];

  static const List<List<String>> _lowerAzerty = [
    ['a', 'z', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
    ['q', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l', 'm'],
    ['w', 'x', 'c', 'v', 'b', 'n', "'", ','],
  ];

  static const List<List<String>> _lowerQwertz = [
    ['q', 'w', 'e', 'r', 't', 'z', 'u', 'i', 'o', 'p'],
    ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l', "'"],
    ['y', 'x', 'c', 'v', 'b', 'n', 'm', ','],
  ];

  /// Large targets for PINs and ports, phone dialer arrangement.
  static const List<List<String>> numberPad = [
    ['1', '2', '3'],
    ['4', '5', '6'],
    ['7', '8', '9'],
    ['.', '0', 'BACKSPACE'],
    ['CURSORL', 'CURSORR', 'DONE'],
  ];

  /// The bottom row: the [extras] this field offers, then paste, the caret
  /// keys and Done. The first sits under the mode rail, and space fills the
  /// cells between it and the rest.
  static List<String> bottomRow(List<String> extras) {
    final keys = [...extras, 'PASTE'];
    final right = [...keys.skip(1), 'CURSORL', 'CURSORR'];
    return [
      keys.first,
      for (var i = right.length; i < 10; i++) 'SPACE',
      ...right,
      'DONE',
    ];
  }

  /// Rows are twelve cells: the mode rail, ten characters and the
  /// action column. A key repeated in neighboring cells is one key spanning
  /// them, so Delete and Done each cover two rows and space covers several
  /// columns. The semicolon is left out, it sits behind ':' and ','.
  static const List<List<String>> numericRows = [
    ['MODE_LOWER', '1', '2', '3', '4', '5', '6', '7', '8', '9', '0', 'BACKSPACE'],
    ['MODE_UPPER', '!', '@', '#', r'$', '%', '^', '&', '*', '(', ')', 'BACKSPACE'],
    ['MODE_NUM', '-', '_', '=', '+', ':', "'", '?', '/', ',', '.', 'DONE'],
  ];

  static final Map<KeyboardLayoutVariant, List<List<String>>> _upperCache = {};
  static final Map<(KeyboardLayoutVariant, bool), List<List<String>>>
  _letterCache = {};

  static List<List<String>> letterRows(
    KeyboardLayoutVariant variant, {
    required bool shifted,
  }) {
    return _letterCache.putIfAbsent((variant, shifted), () {
      final rows = shifted ? upperFor(variant) : lowerFor(variant);
      return [
        ['MODE_LOWER', ...rows[0], 'BACKSPACE'],
        ['MODE_UPPER', ...rows[1], 'BACKSPACE'],
        ['MODE_NUM', ...rows[2], '.', '@', 'DONE'],
      ];
    });
  }

  static List<List<String>> lowerFor(KeyboardLayoutVariant variant) {
    switch (variant) {
      case KeyboardLayoutVariant.qwerty:
        return _lowerQwerty;
      case KeyboardLayoutVariant.azerty:
        return _lowerAzerty;
      case KeyboardLayoutVariant.qwertz:
        return _lowerQwertz;
    }
  }

  static List<List<String>> upperFor(KeyboardLayoutVariant variant) {
    return _upperCache.putIfAbsent(
      variant,
      () => lowerFor(variant)
          .map((row) => row.map(_shiftKey).toList(growable: false))
          .toList(growable: false),
    );
  }

  static String _shiftKey(String key) {
    if (key == "'") return '"';
    return key.toUpperCase();
  }

  static bool hasAlternates(String key) =>
      (alternateCharacters[key]?.length ?? 0) > 1;

  static KeyboardLayoutVariant variantForLocale(Locale? locale) {
    switch (locale?.languageCode) {
      case 'fr':
        return KeyboardLayoutVariant.azerty;
      case 'de':
      case 'cs':
      case 'sk':
      case 'hu':
      case 'hr':
      case 'sl':
        return KeyboardLayoutVariant.qwertz;
      default:
        return KeyboardLayoutVariant.qwerty;
    }
  }

  static const Map<String, List<String>> alternateCharacters = {
    'a': ['a', 'à', 'á', 'â', 'ä', 'ã', 'å', 'æ'],
    'A': ['A', 'À', 'Á', 'Â', 'Ä', 'Ã', 'Å', 'Æ'],
    'c': ['c', 'ç'],
    'C': ['C', 'Ç'],
    'e': ['e', 'è', 'é', 'ê', 'ë', 'ē'],
    'E': ['E', 'È', 'É', 'Ê', 'Ë', 'Ē'],
    'i': ['i', 'ì', 'í', 'î', 'ï', 'ī'],
    'I': ['I', 'Ì', 'Í', 'Î', 'Ï', 'Ī'],
    'n': ['n', 'ñ'],
    'N': ['N', 'Ñ'],
    'o': ['o', 'ò', 'ó', 'ô', 'ö', 'õ', 'ø', 'œ'],
    'O': ['O', 'Ò', 'Ó', 'Ô', 'Ö', 'Õ', 'Ø', 'Œ'],
    's': ['s', 'ß', 'ś', 'š'],
    'S': ['S', 'Ś', 'Š'],
    'u': ['u', 'ù', 'ú', 'û', 'ü', 'ū'],
    'U': ['U', 'Ù', 'Ú', 'Û', 'Ü', 'Ū'],
    'y': ['y', 'ý', 'ÿ'],
    'Y': ['Y', 'Ý', 'Ÿ'],
    'z': ['z', 'ž', 'ź', 'ż'],
    'Z': ['Z', 'Ž', 'Ź', 'Ż'],
    '.': ['.', '!', '?', ',', ';', ':'],
    ',': [',', ';', ':'],
    '?': ['?', '!', '¿', '¡'],
    '!': ['!', '¡'],
    '-': ['-', '_', '–', '—'],
    '_': ['_', '-'],
    '@': ['@', '.com', '.net', '.org'],
    '"': ['"', "'"],
    "'": ["'", '"'],
    '(': ['(', '[', '{', '<'],
    ')': [')', ']', '}', '>'],
    '/': ['/', r'\', '|'],
    '=': ['=', '~', '≠'],
    ':': [':', ';'],
  };
}

class _KeyboardChip {
  final String label;
  final String value;
  final bool submitOnTap;
  final bool replaceOnTap;

  const _KeyboardChip({
    required this.label,
    required this.value,
    this.submitOnTap = false,
    this.replaceOnTap = false,
  });
}

class CustomKeyboard extends StatefulWidget {
  static KeyboardStrings strings = const KeyboardStrings();

  /// Chinese input. Null leaves the keyboard without its 中/英 key.
  static TextComposer? composer;

  /// Null on a device with no speech recognizer, which hides the microphone.
  static KeyboardVoice? voice;

  /// Null where a phone can't reach the app, which hides the phone key.
  static KeyboardPhone? phone;

  /// Whether the last field was left typing Chinese, so the next one starts
  /// the same way. Null until the key is used, when the app language decides.
  static bool? _composeChoice;

  /// The keyboard that last used [composer] or [voice]. A settings preview can
  /// show another one, which must leave them alone when it goes.
  static CustomKeyboardState? _inputUser;

  /// The keyboard [phone] is open for. An older one closing must not close it.
  static CustomKeyboardState? _phoneUser;

  @visibleForTesting
  static void resetInputs() {
    composer = null;
    voice = null;
    phone = null;
    _composeChoice = null;
    _inputUser = null;
    _phoneUser = null;
  }

  final KeyboardController keyboardController;
  final KeyboardType keyboardType;
  final InputPurpose inputPurpose;
  final FocusNode focusNode;
  final KeyboardSuggestionBuilder? suggestionsBuilder;
  final List<String> recentSuggestions;
  final bool obscureText;

  /// Only a picture of a keyboard, so a phone has nothing to type into.
  final bool isPreview;

  /// Opens on the phone key's page instead of the keys.
  final bool startOnPhone;

  const CustomKeyboard({
    super.key,
    required this.keyboardController,
    required this.focusNode,
    this.keyboardType = KeyboardType.alphabetic,
    this.inputPurpose = InputPurpose.text,
    this.suggestionsBuilder,
    this.recentSuggestions = const [],
    this.obscureText = false,
    this.isPreview = false,
    this.startOnPhone = false,
  });

  @override
  State<CustomKeyboard> createState() => CustomKeyboardState();
}

class CustomKeyboardState extends State<CustomKeyboard> {
  final ValueNotifier<int> _selectedRow = ValueNotifier<int>(0);
  final ValueNotifier<int> _selectedCol = ValueNotifier<int>(0);
  final ValueNotifier<int> _selectedChip = ValueNotifier<int>(0);
  final ValueNotifier<bool> _isShifted = ValueNotifier<bool>(false);
  late final ValueNotifier<KeyboardType> _activeType;
  final ValueNotifier<List<String>?> _alternateOptions =
      ValueNotifier<List<String>?>(null);
  final ValueNotifier<int> _alternateIndex = ValueNotifier<int>(0);
  final ValueNotifier<bool> _composes = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _phoneOpen = ValueNotifier<bool>(false);
  final ValueNotifier<String?> _notice = ValueNotifier<String?>(null);

  bool _pendingAlternateSelect = false;

  // Whether holding OK acts again. Decided as it goes down, since the press
  // can move focus to a key that repeats.
  bool _holdRepeats = false;
  bool _alternateAwaitingSelectRelease = false;

  // The app's back handler sees each Back before this keyboard does. When it
  // closes a popup, the same press reaching here must not close the keyboard.
  bool _backClosedPopup = false;

  // Counts up when a dictation ends, so words it still hears are dropped.
  int _dictation = 0;
  bool _dictationStarting = false;
  // Kept while open, so a failing recognizer doesn't move the keys.
  final bool _voiceFailed = !(CustomKeyboard.voice?.isAvailable ?? true);
  bool _insertingHeard = false;

  // Set while this keyboard is showing and allows phone input.
  KeyboardPhone? _phone;

  KeyboardLayoutVariant _layoutVariant = KeyboardLayoutVariant.qwerty;

  Timer? _suggestionsDebounce;
  int _suggestionRequestGeneration = 0;
  String _lastControllerText = '';
  List<String> _searchSuggestions = const [];

  String get _selectedKey => _selectedRow.value < 0
      ? ''
      : _currentLayout[_selectedRow.value][_selectedCol.value];

  bool get _usesNumberPad => widget.inputPurpose == InputPurpose.numeric;

  TextComposer? get _composer =>
      _composes.value && _canCompose ? CustomKeyboard.composer : null;

  bool get _isComposing => _composer?.isComposing ?? false;

  bool get _isPassword =>
      widget.obscureText || widget.inputPurpose == InputPurpose.password;

  bool get _canCompose =>
      CustomKeyboard.composer != null &&
      !_isPassword &&
      const {
        InputPurpose.text,
        InputPurpose.search,
        InputPurpose.username,
      }.contains(widget.inputPurpose);

  bool get _canDictate =>
      CustomKeyboard.voice != null &&
      !_voiceFailed &&
      !_isPassword &&
      const {
        InputPurpose.text,
        InputPurpose.search,
      }.contains(widget.inputPurpose);

  // The phone's page travels over the network in the clear, which is no way
  // to send a password.
  bool get _canUsePhone =>
      CustomKeyboard.phone != null &&
      !_isPassword &&
      !_usesNumberPad;

  List<List<String>> get _currentLayout {
    if (_usesNumberPad) {
      return KeyboardLayouts.numberPad;
    }
    return [
      ...(_activeType.value == KeyboardType.numeric
          ? KeyboardLayouts.numericRows
          : KeyboardLayouts.letterRows(
              _layoutVariant,
              shifted: _isShifted.value,
            )),
      KeyboardLayouts.bottomRow([
        if (_canCompose) 'LANG',
        if (_canUsePhone) 'PHONE',
        if (_canDictate) 'MIC',
      ]),
    ];
  }

  /// Recent entries as chips, filtered down as typing narrows them.
  List<_KeyboardChip> _recentChips({
    bool submitOnTap = false,
    bool replaceOnTap = false,
  }) {
    final query = widget.keyboardController.text.trim().toLowerCase();
    final unique = <String>[];
    final seen = <String>{};

    for (final entry in widget.recentSuggestions) {
      final value = entry.trim();
      if (value.isEmpty) continue;
      final normalized = value.toLowerCase();
      if (normalized == query) continue;
      if (query.isNotEmpty && !normalized.contains(query)) continue;
      if (seen.add(normalized)) {
        unique.add(value);
      }
      if (unique.length >= 5) break;
    }

    return unique
        .map(
          (value) => _KeyboardChip(
            label: value,
            value: value,
            submitOnTap: submitOnTap,
            replaceOnTap: replaceOnTap,
          ),
        )
        .toList(growable: false);
  }

  List<_KeyboardChip> get _contextChips {
    if (_isComposing) {
      return [
        for (final candidate in _composer!.candidates)
          _KeyboardChip(label: candidate, value: candidate),
      ];
    }
    switch (widget.inputPurpose) {
      case InputPurpose.url:
        return [
          ..._recentChips(replaceOnTap: true),
          const _KeyboardChip(label: 'https://', value: 'https://'),
          const _KeyboardChip(label: 'http://', value: 'http://'),
          const _KeyboardChip(label: 'www.', value: 'www.'),
          const _KeyboardChip(label: 'jellyfin', value: 'jellyfin'),
          const _KeyboardChip(label: '.com', value: '.com'),
          const _KeyboardChip(label: '.org', value: '.org'),
          const _KeyboardChip(label: '.net', value: '.net'),
          const _KeyboardChip(label: ':8096', value: ':8096'),
          const _KeyboardChip(label: '/', value: '/'),
        ];
      case InputPurpose.email:
        return const [
          _KeyboardChip(label: '@gmail.com', value: '@gmail.com'),
          _KeyboardChip(label: '@outlook.com', value: '@outlook.com'),
          _KeyboardChip(label: '@icloud.com', value: '@icloud.com'),
          _KeyboardChip(label: '@yahoo.com', value: '@yahoo.com'),
          _KeyboardChip(label: '.com', value: '.com'),
          _KeyboardChip(label: '.', value: '.'),
        ];
      case InputPurpose.username:
        // Picking a remembered name fills the field and moves on, the same
        // flow as tapping a search suggestion.
        return _recentChips(submitOnTap: true);
      case InputPurpose.search:
        final query = widget.keyboardController.text.trim();
        final source = query.isEmpty
            ? widget.recentSuggestions
            : _searchSuggestions;
        final unique = <String>[];
        final seen = <String>{};

        for (final entry in source) {
          final value = entry.trim();
          if (value.isEmpty) continue;
          final normalized = value.toLowerCase();
          if (normalized == query.toLowerCase()) continue;
          if (seen.add(normalized)) {
            unique.add(value);
          }
          if (unique.length >= 5) break;
        }

        return unique
            .map(
              (value) =>
                  _KeyboardChip(label: value, value: value, submitOnTap: true),
            )
            .toList(growable: false);
      case InputPurpose.text:
      // Passwords never surface stored values on screen.
      case InputPurpose.password:
      case InputPurpose.numeric:
        return const [];
    }
  }

  @override
  void initState() {
    super.initState();
    _phoneOpen.value = widget.startOnPhone;
    _activeType = ValueNotifier<KeyboardType>(widget.keyboardType);
    _selectedCol.value = _homeCol;
    widget.keyboardController.dismissPopup = _dismissPopup;
    _lastControllerText = widget.keyboardController.text;
    widget.keyboardController.addListener(_onControllerChanged);
    _refreshSearchSuggestions(immediate: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final variant = KeyboardLayouts.variantForLocale(
      Localizations.maybeLocaleOf(context),
    );
    if (variant != _layoutVariant) {
      _layoutVariant = variant;
      _resetSelection();
    }
    // Names are mostly typed in Latin letters, so a username starts there.
    _composes.value =
        widget.inputPurpose != InputPurpose.username &&
        (CustomKeyboard._composeChoice ??
            const {
              'zh',
              'yue',
            }.contains(Localizations.maybeLocaleOf(context)?.languageCode));
    _syncPhone();
  }

  @override
  void didUpdateWidget(CustomKeyboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPhone();
    if (oldWidget.keyboardType != widget.keyboardType) {
      _activeType.value = widget.keyboardType;
      _resetSelection();
    }

    final inputPurposeChanged = oldWidget.inputPurpose != widget.inputPurpose;
    final suggestionsBuilderChanged =
        oldWidget.suggestionsBuilder != widget.suggestionsBuilder;
    final recentsChanged = !listEquals(
      oldWidget.recentSuggestions,
      widget.recentSuggestions,
    );

    if (inputPurposeChanged || suggestionsBuilderChanged || recentsChanged) {
      _refreshSearchSuggestions(immediate: true);
      if (_selectedRow.value < 0 && _contextChips.isEmpty) {
        _selectedRow.value = 0;
      }
    }
  }

  void _onControllerChanged() {
    _syncPhone();
    if (!widget.keyboardController.isVisible) {
      _phoneOpen.value = false;
      _stopInputs();
      return;
    }
    final next = widget.keyboardController.text;
    if (next == _lastControllerText) return;
    _lastControllerText = next;

    // The next words heard would undo an edit made while dictating.
    if (!_insertingHeard) {
      _endDictation();
      _notice.value = null;
    }

    _refreshSearchSuggestions();

    if (_selectedRow.value < 0 && _contextChips.isEmpty) {
      _selectedRow.value = 0;
    }
  }

  void _refreshSearchSuggestions({bool immediate = false}) {
    if (widget.inputPurpose != InputPurpose.search ||
        widget.suggestionsBuilder == null) {
      _suggestionsDebounce?.cancel();
      _suggestionRequestGeneration++;
      if (_searchSuggestions.isNotEmpty) {
        setState(() => _searchSuggestions = const []);
      }
      return;
    }

    final query = widget.keyboardController.text.trim();
    if (query.isEmpty) {
      _suggestionRequestGeneration++;
      if (_searchSuggestions.isNotEmpty) {
        setState(() => _searchSuggestions = const []);
      }
      _suggestionsDebounce?.cancel();
      return;
    }

    _suggestionsDebounce?.cancel();

    Future<void> runFetch() async {
      final generation = ++_suggestionRequestGeneration;
      try {
        final results = await widget.suggestionsBuilder!.call(query);
        if (!mounted || generation != _suggestionRequestGeneration) return;

        final normalized = <String>[];
        final seen = <String>{};
        for (final result in results) {
          final value = result.trim();
          if (value.isEmpty) continue;
          final key = value.toLowerCase();
          if (key == query.toLowerCase()) continue;
          if (seen.add(key)) {
            normalized.add(value);
          }
          if (normalized.length >= 5) break;
        }

        setState(() {
          _searchSuggestions = normalized;
        });
      } catch (_) {
        if (!mounted || generation != _suggestionRequestGeneration) return;
        setState(() {
          _searchSuggestions = const [];
        });
      }
    }

    if (immediate) {
      runFetch();
      return;
    }

    _suggestionsDebounce = Timer(const Duration(milliseconds: 280), runFetch);
  }

  // Opens on the first letter rather than the mode rail beside it.
  int get _homeCol => _usesNumberPad ? 0 : 1;

  void _resetSelection() {
    _selectedRow.value = 0;
    _selectedCol.value = _homeCol;
    _selectedChip.value = 0;
  }

  void _onMove(int dRow, int dCol) {
    final chips = _contextChips;

    if (_selectedRow.value < 0) {
      if (dRow > 0) {
        _selectedRow.value = 0;
        _selectedCol.value = _selectedCol.value.clamp(
          0,
          _currentLayout[0].length - 1,
        );
        return;
      }

      if (dCol != 0 && chips.isNotEmpty) {
        final rowLength = chips.length;
        var nextChip = _selectedChip.value + dCol;
        // A long run of candidates stops at its ends, since wrapping past
        // the last would lose the place.
        nextChip = _isComposing
            ? nextChip.clamp(0, rowLength - 1)
            : nextChip % rowLength;
        _selectedChip.value = nextChip;
      }
      return;
    }

    final layout = _currentLayout;
    final row = _selectedRow.value;
    final col = _selectedCol.value;
    final key = layout[row][col];
    int nextRow = row;
    int nextCol = col;

    // A key repeated in neighboring cells is one key spanning them (Delete,
    // Done and space), so a move steps past the rest of its cells.
    if (dRow != 0) {
      do {
        nextRow += dRow;
      } while (nextRow >= 0 &&
          nextRow < layout.length &&
          layout[nextRow][col.clamp(0, layout[nextRow].length - 1)] == key);

      if (nextRow < 0 && chips.isNotEmpty) {
        _selectedRow.value = -1;
        _selectedChip.value = _selectedChip.value.clamp(0, chips.length - 1);
        _dismissAlternates();
        return;
      }
      nextRow = nextRow.clamp(0, layout.length - 1);
      nextCol = col.clamp(0, layout[nextRow].length - 1);
    } else {
      final int rowLength = layout[row].length;
      do {
        nextCol = (nextCol + dCol) % rowLength;
        if (nextCol < 0) nextCol += rowLength;
      } while (layout[row][nextCol] == key && nextCol != col);
    }

    _selectedRow.value = nextRow;
    _selectedCol.value = nextCol;

    if (_alternateOptions.value != null) {
      _dismissAlternates();
    }
  }

  void _onAction() {
    if (_selectedRow.value < 0) {
      final chips = _contextChips;
      if (chips.isEmpty) return;

      final chipIndex = _selectedChip.value.clamp(0, chips.length - 1);
      if (_isComposing) {
        _chooseCandidate(chipIndex);
        return;
      }
      final chip = chips[chipIndex];
      if (chip.submitOnTap || chip.replaceOnTap) {
        widget.keyboardController.setText(chip.value);
      } else {
        widget.keyboardController.insertText(chip.value);
      }
      if (chip.submitOnTap) {
        widget.keyboardController.hide(true);
      }
      return;
    }

    final key = _currentLayout[_selectedRow.value][_selectedCol.value];
    final controller = widget.keyboardController;

    switch (key) {
      case 'BACKSPACE':
        _backspace();
        return;
      case 'SPACE' when _isComposing:
      case 'DONE' when _isComposing:
        _chooseCandidate(0);
        return;
      case 'MODE_LOWER':
      case 'MODE_UPPER':
      case 'MODE_NUM':
        // Every layout has the same shape, so focus stays on the rail.
        _activeType.value = key == 'MODE_NUM'
            ? KeyboardType.numeric
            : KeyboardType.alphabetic;
        _isShifted.value = key == 'MODE_UPPER';
        return;
    }
    if (key.length == 1) {
      _type(key);
      return;
    }

    // The rest act on the field itself, so what's being typed lands first.
    _commitLetters();
    switch (key) {
      case 'SPACE':
        controller.addSpace();
      case 'CURSORL':
        controller.moveCursor(-1);
      case 'CURSORR':
        controller.moveCursor(1);
      case 'PASTE':
        _pasteFromClipboard();
      case 'DONE':
        controller.hide(true);
      case 'LANG':
        CustomKeyboard._composeChoice = _composes.value = !_composes.value;
      case 'PHONE':
        _endDictation();
        if (CustomKeyboard._phoneUser != this) _openPhone();
        _phoneOpen.value = true;
      case 'MIC':
        unawaited(_toggleVoice());
    }
  }

  /// Types one character, through the composer when it takes it.
  void _type(String character) {
    final composer = _composer;
    if (composer != null && composer.type(character)) {
      CustomKeyboard._inputUser = this;
      _onComposed();
      return;
    }
    _commitLetters();
    widget.keyboardController.addCharacter(character);
  }

  void _backspace() {
    if (_isComposing) {
      _composer!.backspace();
      _onComposed();
      return;
    }
    widget.keyboardController.backspace();
  }

  void _chooseCandidate(int index) {
    // Letters that spell nothing have no candidates, so they stay letters.
    if (_composer?.candidates.isEmpty ?? false) {
      _commitLetters();
      return;
    }
    final text = _composer?.choose(index);
    if (text != null) widget.keyboardController.insertText(text);
    _onComposed();
  }

  /// Ends a composition by typing its letters as they are.
  void _commitLetters() {
    if (!_isComposing) return;
    final letters = _composer!.composing.replaceAll("'", '');
    _composer!.reset();
    widget.keyboardController.insertText(letters);
    _onComposed();
  }

  void _onComposed() {
    if (!mounted) return;
    setState(() {
      _selectedChip.value = 0;
      if (_selectedRow.value < 0 && !_isComposing) _selectedRow.value = 0;
    });
  }

  Future<void> _toggleVoice() async {
    final voice = CustomKeyboard.voice;
    if (voice == null || _dictationStarting) return;
    if (voice.isListening) {
      await voice.stop();
      return;
    }
    _notice.value = null;
    // What's heard goes in at the caret, and each longer guess replaces the
    // one before it.
    final controller = widget.keyboardController;
    final before = controller.text.substring(0, controller.cursor);
    final after = controller.text.substring(controller.cursor);
    final dictation = ++_dictation;
    CustomKeyboard._inputUser = this;
    _dictationStarting = true;
    await voice.start(
      context: context,
      onText: (heard) {
        if (dictation != _dictation) return;
        _insertingHeard = true;
        controller.setTextAt(
          '$before$heard$after',
          before.length + heard.length,
        );
        _insertingHeard = false;
      },
      onError: (message) {
        // Someone typing pinyin has moved on from speaking.
        if (dictation == _dictation && !_isComposing) _notice.value = message;
      },
    );
    _dictationStarting = false;
    // Starting can take a while, and stop does nothing until it's done.
    if (dictation != _dictation) await voice.stop();
  }

  void _endDictation() {
    _dictation++;
    final voice = CustomKeyboard.voice;
    if (CustomKeyboard._inputUser == this &&
        voice != null &&
        voice.isListening) {
      unawaited(voice.stop());
    }
  }

  /// The composer and the microphone are shared by every keyboard, so a
  /// closing one lets go of both before the next one opens.
  void _stopInputs() {
    _endDictation();
    if (CustomKeyboard._inputUser != this) return;
    CustomKeyboard.composer?.reset();
    CustomKeyboard._inputUser = null;
  }

  /// Lets the phone type into this field once each time the keyboard shows,
  /// until the keyboard goes.
  void _syncPhone() {
    final offered =
        widget.keyboardController.isVisible &&
        _canUsePhone &&
        !widget.isPreview;
    if (offered == (_phone != null)) return;
    offered ? _openPhone() : _closePhone();
  }

  void _openPhone() {
    CustomKeyboard._phoneUser?._phone?.close();
    CustomKeyboard._phoneUser = this;
    _phone = CustomKeyboard.phone
      ?..open(
        readText: () => widget.keyboardController.text,
        onText: _onPhoneText,
        onSubmit: () {
          if (CustomKeyboard._phoneUser == this) {
            widget.keyboardController.hide(true);
          }
        },
      );
  }

  void _closePhone() {
    final phone = _phone;
    _phone = null;
    if (CustomKeyboard._phoneUser != this) return;
    CustomKeyboard._phoneUser = null;
    phone?.close();
  }

  void _onPhoneText(String text) {
    // It can still be on its way when the keyboard closes.
    if (CustomKeyboard._phoneUser != this) return;
    // The phone sends the whole text, so letters still being composed here
    // have no place in it.
    if (_isComposing) {
      _composer!.reset();
      _onComposed();
    }
    widget.keyboardController.setText(text);
  }

  Future<void> _pasteFromClipboard() async {
    String? value;
    try {
      value = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      return;
    }
    if (!mounted || value == null) return;
    // Line breaks have no home in a single line field, and clipboard
    // managers love trailing ones.
    final sanitized = value
        .replaceAll(RegExp(r'[\r\n]+$'), '')
        .replaceAll(RegExp(r'[\r\n]+'), ' ');
    if (sanitized.isEmpty) return;
    widget.keyboardController.insertText(sanitized);
  }

  List<String>? _alternatesForKey(String key) =>
      KeyboardLayouts.alternateCharacters[key];

  bool _openAlternatesForKey(String key) {
    final options = _alternatesForKey(key);
    if (options == null || options.isEmpty) return false;
    _alternateOptions.value = options;
    _alternateIndex.value = 0;
    _alternateAwaitingSelectRelease = true;
    return true;
  }

  /// Closes whatever is open above the keys, most recent first.
  bool _closeTopmost() {
    if (_phoneOpen.value) {
      _phoneOpen.value = false;
    } else if (_alternateOptions.value != null) {
      _dismissAlternates();
    } else if (_isComposing) {
      _composer!.reset();
      _onComposed();
    } else {
      return false;
    }
    return true;
  }

  bool _dismissPopup() => _backClosedPopup = _closeTopmost();

  void _goBack() {
    _cancelSelectHold();
    if (!_closeTopmost()) widget.keyboardController.hide(false);
  }

  void _dismissAlternates() {
    _alternateOptions.value = null;
    _alternateIndex.value = 0;
    _alternateAwaitingSelectRelease = false;
  }

  void _commitAlternateSelection() {
    final options = _alternateOptions.value;
    if (options == null || options.isEmpty) return;
    _commitLetters();
    widget.keyboardController.addCharacter(options[_alternateIndex.value]);
    _dismissAlternates();
  }

  void _handleAlternateMove(int delta) {
    final options = _alternateOptions.value;
    if (options == null || options.isEmpty) return;

    final next = (_alternateIndex.value + delta) % options.length;
    _alternateIndex.value = next < 0 ? next + options.length : next;
  }

  void _startSelectHold() {
    _holdRepeats = const {
      'BACKSPACE',
      'CURSORL',
      'CURSORR',
    }.contains(_selectedKey);
    if (_selectedRow.value < 0) {
      _onAction();
      return;
    }

    final key = _selectedKey;
    if (_alternatesForKey(key) == null) {
      _onAction();
      return;
    }

    _pendingAlternateSelect = true;
  }

  void _finishSelectHold() {
    final shouldCommitBaseKey = _pendingAlternateSelect;
    _cancelSelectHold();
    if (shouldCommitBaseKey) {
      _onAction();
    }
  }

  void _cancelSelectHold() {
    _pendingAlternateSelect = false;
    _holdRepeats = false;
  }

  static bool _isArrow(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowUp ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight;

  KeyEventResult _handleKey(KeyEvent event) {
    if (event is KeyDownEvent && _backClosedPopup) {
      _backClosedPopup = false;
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.exit ||
          key == LogicalKeyboardKey.goBack) {
        return KeyEventResult.handled;
      }
    }
    if (_phoneOpen.value) {
      // The phone has the typing, so all the remote does here is close it. The
      // release of the press that opened it lands here too.
      if (event is KeyDownEvent &&
          (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.select ||
              event.logicalKey == LogicalKeyboardKey.escape ||
              event.logicalKey == LogicalKeyboardKey.exit ||
              event.logicalKey == LogicalKeyboardKey.goBack)) {
        _phoneOpen.value = false;
      }
      return KeyEventResult.handled;
    }

    if (_alternateOptions.value != null) {
      if (event is! KeyDownEvent &&
          event is! KeyRepeatEvent &&
          event is! KeyUpEvent) {
        return KeyEventResult.ignored;
      }

      if (event is KeyUpEvent &&
          (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.select)) {
        if (_alternateAwaitingSelectRelease) {
          _alternateAwaitingSelectRelease = false;
          return KeyEventResult.handled;
        }
        return KeyEventResult.handled;
      }

      if (event is KeyUpEvent &&
          (event.logicalKey == LogicalKeyboardKey.escape ||
              event.logicalKey == LogicalKeyboardKey.exit ||
              event.logicalKey == LogicalKeyboardKey.goBack)) {
        return KeyEventResult.handled;
      }

      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }

      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
        _handleAlternateMove(-1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        _handleAlternateMove(-1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
        _handleAlternateMove(1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        _handleAlternateMove(1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.select) {
        if (_alternateAwaitingSelectRelease) {
          return KeyEventResult.handled;
        }
        _commitAlternateSelection();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.escape ||
          event.logicalKey == LogicalKeyboardKey.exit ||
          event.logicalKey == LogicalKeyboardKey.goBack) {
        _dismissAlternates();
        return KeyEventResult.handled;
      }
      return KeyEventResult.handled;
    }

    if (event is KeyUpEvent) {
      if (event.logicalKey == LogicalKeyboardKey.escape ||
          event.logicalKey == LogicalKeyboardKey.exit ||
          event.logicalKey == LogicalKeyboardKey.goBack) {
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.select) {
        _finishSelectHold();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _backspace();
      return KeyEventResult.handled;
    }

    final handlers = {
      LogicalKeyboardKey.arrowUp: () => _onMove(-1, 0),
      LogicalKeyboardKey.arrowDown: () => _onMove(1, 0),
      LogicalKeyboardKey.arrowLeft: () => _onMove(0, -1),
      LogicalKeyboardKey.arrowRight: () => _onMove(0, 1),
      LogicalKeyboardKey.escape: _goBack,
      LogicalKeyboardKey.exit: _goBack,
      LogicalKeyboardKey.goBack: _goBack,
    };

    if ((event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.select) &&
        event is KeyDownEvent) {
      _startSelectHold();
      return KeyEventResult.handled;
    }

    if ((event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.select) &&
        event is KeyRepeatEvent) {
      if (_pendingAlternateSelect && _selectedRow.value >= 0) {
        _pendingAlternateSelect = false;
        _openAlternatesForKey(_selectedKey);
      } else if (_holdRepeats) {
        _onAction();
      }
      return KeyEventResult.handled;
    }

    if (handlers.containsKey(event.logicalKey)) {
      // Moving on before OK is up types the key it went down on, not the next.
      if (_isArrow(event.logicalKey)) _finishSelectHold();
      handlers[event.logicalKey]?.call();
      return KeyEventResult.handled;
    }

    final character = event.character;
    if (character != null && character.isNotEmpty) {
      final charCode = character.codeUnitAt(0);
      if ((charCode >= 32 && charCode <= 126) || charCode > 127) {
        if (character == ' ' && _isComposing) {
          _chooseCandidate(0);
        } else {
          _type(character);
        }
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  _KeyboardPalette get _palette {
    final accent = AppColorScheme.accent;
    return _KeyboardPalette(
      accent: accent,
      accentText: Color.lerp(accent, Colors.white, 0.55)!,
      // Dark text where the accent is light enough to carry it, the 0.19 cut
      // is where the two contrast ratios meet.
      textOnSelected: accent.computeLuminance() > 0.19
          ? const Color(0xFF04131A)
          : Colors.white,
    );
  }

  String get _doneLabel => widget.inputPurpose == InputPurpose.search
      ? CustomKeyboard.strings.search
      : CustomKeyboard.strings.done;

  void _tapKey(int row, int col) {
    _selectedRow.value = row;
    _selectedCol.value = col;
    _onAction();
  }

  void _longPressKey(int row, int col) {
    _selectedRow.value = row;
    _selectedCol.value = col;
    final key = _currentLayout[row][col];
    if (key == 'BACKSPACE') {
      _composer?.reset();
      _onComposed();
      widget.keyboardController.clear();
      return;
    }
    _openAlternatesForKey(key);
  }

  void _tapAlternate(int index) {
    _alternateIndex.value = index;
    _commitAlternateSelection();
  }

  void _tapChip(int index) {
    _selectedRow.value = -1;
    _selectedChip.value = index;
    _onAction();
  }

  Widget _buildKeyboard(List<_KeyboardChip> chips) {
    return _KeyboardView(
      layout: _currentLayout,
      numberPad: _usesNumberPad,
      selectedRow: _selectedRow.value,
      selectedCol: _selectedCol.value,
      selectedChip: _selectedChip.value,
      chips: chips,
      composing: _isComposing ? _composer!.composing : '',
      composes: _composer != null,
      listening: CustomKeyboard.voice?.isListening ?? false,
      notice: _notice.value,
      text: widget.keyboardController.text,
      cursor: widget.keyboardController.cursor,
      obscureText: widget.obscureText,
      activeMode: _activeType.value == KeyboardType.numeric
          ? 'MODE_NUM'
          : (_isShifted.value ? 'MODE_UPPER' : 'MODE_LOWER'),
      alternateOptions: _alternateOptions.value,
      alternateIndex: _alternateIndex.value,
      doneLabel: _doneLabel,
      doneIcon: widget.inputPurpose == InputPurpose.search
          ? Icons.search_rounded
          : Icons.check_rounded,
      palette: _palette,
      onKeyTapped: _tapKey,
      onKeyLongPressed: _longPressKey,
      onAlternateTapped: _tapAlternate,
      onChipTapped: _tapChip,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.keyboardController,
      builder: (context, _) {
        if (!widget.keyboardController.isVisible) {
          return const SizedBox.shrink();
        }

        final chips = _contextChips;
        if (_selectedRow.value < 0 && chips.isEmpty) {
          _selectedRow.value = 0;
        }
        if (chips.isNotEmpty && _selectedChip.value >= chips.length) {
          _selectedChip.value = chips.length - 1;
        }

        final keys = Focus(
          focusNode: widget.focusNode,
          onKeyEvent: (_, e) => _handleKey(e),
          autofocus: true,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              _selectedRow,
              _selectedCol,
              _selectedChip,
              _activeType,
              _isShifted,
              _alternateOptions,
              _alternateIndex,
              _composes,
              _notice,
              CustomKeyboard.voice,
            ]),
            builder: (context, _) => _buildKeyboard(chips),
          ),
        );

        final keyboard = SizedBox.expand(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () {
              _commitLetters();
              widget.keyboardController.hide(true);
            },
            child: ColoredBox(
              color: _KeyboardPalette.scrim,
              child: SafeArea(
                top: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: _buildFrame(keys),
                ),
              ),
            ),
          ),
        );
        return ValueListenableBuilder<bool>(
          valueListenable: _phoneOpen,
          builder: (context, phoneOpen, _) {
            final showsPhone = phoneOpen && _canUsePhone;
            return Stack(
              fit: StackFit.expand,
              children: [
                // Kept, since the remote's keys still come in through it.
                Offstage(offstage: showsPhone, child: keyboard),
                if (showsPhone)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _phoneOpen.value = false,
                    child: CustomKeyboard.phone!.buildPage(context),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildFrame(Widget keys) {
    return GestureDetector(
      onTap: () {},
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: _KeyboardPalette.panel,
          border: Border(top: _KeyboardPalette.panelBorder),
          boxShadow: [
            BoxShadow(
              color: Color(0x80000000),
              blurRadius: 60,
              offset: Offset(0, -30),
            ),
          ],
        ),
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
            child: Center(
              heightFactor: 1,
              child: FittedBox(fit: BoxFit.scaleDown, child: keys),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _cancelSelectHold();
    _dismissAlternates();
    if (widget.keyboardController.isVisible) _stopInputs();
    _closePhone();
    _suggestionsDebounce?.cancel();
    widget.keyboardController.removeListener(_onControllerChanged);
    _selectedRow.dispose();
    _selectedCol.dispose();
    _selectedChip.dispose();
    _isShifted.dispose();
    _activeType.dispose();
    _alternateOptions.dispose();
    _alternateIndex.dispose();
    _composes.dispose();
    _phoneOpen.dispose();
    _notice.dispose();
    if (widget.keyboardController.dismissPopup == _dismissPopup) {
      widget.keyboardController.dismissPopup = null;
    }
    super.dispose();
  }
}

class _AlternateCharacterPopup extends StatelessWidget {
  final List<String> options;
  final int selectedIndex;
  final _KeyboardPalette palette;
  final ValueChanged<int> onOptionTapped;

  const _AlternateCharacterPopup({
    required this.options,
    required this.selectedIndex,
    required this.palette,
    required this.onOptionTapped,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: _KeyboardPalette.panel,
        borderRadius: _KeyboardPalette.panelRadius,
        border: Border.fromBorderSide(_KeyboardPalette.panelBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(options.length, (index) {
          final isSelected = index == selectedIndex;
          return GestureDetector(
            onTap: () => onOptionTapped(index),
            child: Container(
              constraints: const BoxConstraints(minWidth: 36),
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              margin: EdgeInsets.only(
                right: index < options.length - 1 ? 6 : 0,
              ),
              decoration: BoxDecoration(
                color: isSelected ? palette.selectedKey : _KeyboardPalette.idleKey,
                borderRadius: _KeyboardPalette.chipRadius,
              ),
              child: Center(
                child: Text(
                  options[index],
                  style: TextStyle(
                    color: isSelected
                        ? palette.textOnSelected
                        : _KeyboardPalette.textMuted,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// The keyboard's colors. Only those that follow the theme's accent vary.
class _KeyboardPalette {
  static const scrim = Color(0x8C040508);
  static const panel = Color(0xF70B0C10);
  static const panelBorder = BorderSide(color: Color(0x12FFFFFF));
  static final panelRadius = BorderRadius.circular(14);
  static const idleKey = Color(0x0FFFFFFF);
  static const functionKey = Color(0x0DFFFFFF);
  static const textPrimary = Color(0xD1FFFFFF);
  static const textMuted = Color(0x73FFFFFF);
  static final chipRadius = BorderRadius.circular(10);

  final Color accent;
  final Color accentText;
  final Color textOnSelected;

  const _KeyboardPalette({
    required this.accent,
    required this.accentText,
    required this.textOnSelected,
  });

  Color get selectedKey => accent;

  List<BoxShadow> get focusGlow => [
    BoxShadow(color: accent.withValues(alpha: 0.18), spreadRadius: 5),
    BoxShadow(
      color: accent.withValues(alpha: 0.28),
      blurRadius: 30,
      offset: const Offset(0, 12),
    ),
  ];
}

const _okCap = Text(
  'OK',
  style: TextStyle(
    color: Color(0xBFFFFFFF),
    fontSize: 10,
    fontWeight: FontWeight.w600,
  ),
);

/// Scrolls its row to keep the chip under focus in view.
class _RevealWhenSelected extends StatefulWidget {
  final bool selected;
  final Widget child;

  const _RevealWhenSelected({required this.selected, required this.child});

  @override
  State<_RevealWhenSelected> createState() => _RevealWhenSelectedState();
}

class _RevealWhenSelectedState extends State<_RevealWhenSelected> {
  @override
  void didUpdateWidget(_RevealWhenSelected oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.selected || oldWidget.selected) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 120),
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A remote button drawn as a small keycap, followed by what it does.
class _KeyHint extends StatelessWidget {
  final Widget cap;
  final String label;

  const _KeyHint({required this.cap, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 18,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0x47FFFFFF)),
            borderRadius: BorderRadius.circular(5),
          ),
          child: cap,
        ),
        const SizedBox(width: 7),
        Text(
          label,
          style: const TextStyle(color: Color(0x8CFFFFFF), fontSize: 11.5),
        ),
      ],
    );
  }
}

/// What the keyboard draws: an echo of the text, the suggestions, and the keys
/// split into a mode rail, a capless character grid and two tall actions.
class _KeyboardView extends StatelessWidget {
  static const double _cell = 52;
  static const double _row = 48;
  static const double _gap = 4;
  static const double _rowGap = 6;
  static const double _rail = 72;
  static const double _action = 148;
  static const double _columnGap = 24;
  static const double _width = 824;
  static const double _padCell = 84;

  final List<List<String>> layout;
  final bool numberPad;
  final int selectedRow;
  final int selectedCol;
  final int selectedChip;
  final List<_KeyboardChip> chips;
  final String text;
  final int cursor;
  final bool obscureText;
  final String activeMode;
  final List<String>? alternateOptions;
  final int alternateIndex;
  final String doneLabel;
  final IconData doneIcon;
  final String composing;
  final bool composes;
  final bool listening;
  final String? notice;
  final _KeyboardPalette palette;
  final void Function(int row, int col) onKeyTapped;
  final void Function(int row, int col) onKeyLongPressed;
  final ValueChanged<int> onAlternateTapped;
  final ValueChanged<int> onChipTapped;

  const _KeyboardView({
    required this.layout,
    required this.numberPad,
    required this.selectedRow,
    required this.selectedCol,
    required this.selectedChip,
    required this.chips,
    required this.text,
    required this.cursor,
    required this.obscureText,
    required this.activeMode,
    required this.alternateOptions,
    required this.alternateIndex,
    required this.doneLabel,
    required this.doneIcon,
    required this.composing,
    required this.composes,
    required this.listening,
    required this.notice,
    required this.palette,
    required this.onKeyTapped,
    required this.onKeyLongPressed,
    required this.onAlternateTapped,
    required this.onChipTapped,
  });

  String? get _selectedKey =>
      selectedRow < 0 ? null : layout[selectedRow][selectedCol];

  @override
  Widget build(BuildContext context) {
    final strings = CustomKeyboard.strings;
    return SizedBox(
      width: numberPad ? 3 * _padCell + 2 * _gap : _width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                Expanded(child: _buildEcho()),
                if (!numberPad) ...[
                  const SizedBox(width: 16),
                  if (listening || notice != null)
                    // Some messages are a whole sentence, which wraps rather
                    // than cover the text.
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      child: Text(
                        listening ? strings.listening : notice!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          color: palette.accentText,
                          fontSize: 13,
                        ),
                      ),
                    )
                  else
                    _KeyHint(cap: _okCap, label: strings.holdForAccents),
                  const SizedBox(width: 16),
                  _KeyHint(
                    cap: const Icon(
                      Icons.arrow_back_rounded,
                      size: 11,
                      color: Color(0xBFFFFFFF),
                    ),
                    label: strings.close,
                  ),
                ],
              ],
            ),
          ),
          // Chinese brings its candidates and takes them away with every word,
          // so their row stays rather than moving the keys each time.
          if (chips.isNotEmpty || composes) ...[
            const SizedBox(height: 10),
            SizedBox(height: 32, child: _buildSuggestions()),
          ],
          const SizedBox(height: 16),
          numberPad ? _buildPad() : _buildKeys(),
        ],
      ),
    );
  }

  Widget _buildEcho() {
    final shown = obscureText ? '•' * text.length : text;
    final split = cursor.clamp(0, shown.length);
    var ghost = '';
    if (!obscureText &&
        composing.isEmpty &&
        text.isNotEmpty &&
        cursor >= text.length) {
      final typed = text.toLowerCase();
      // Only a suggestion that replaces the text can finish it, helpers like
      // https:// are added on instead.
      for (final chip in chips) {
        if ((chip.submitOnTap || chip.replaceOnTap) &&
            chip.label.length > text.length &&
            chip.label.toLowerCase().startsWith(typed)) {
          ghost = chip.label.substring(text.length);
          break;
        }
      }
    }

    // Short text sits at the start, long text keeps its end in view.
    return Align(
      alignment: Alignment.centerLeft,
      child: UnconstrainedBox(
        alignment: Alignment.centerRight,
        constrainedAxis: Axis.vertical,
        clipBehavior: Clip.hardEdge,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(text: shown.substring(0, split)),
              if (composing.isNotEmpty)
                TextSpan(
                  text: composing,
                  style: TextStyle(
                    color: palette.accentText,
                    decoration: TextDecoration.underline,
                    decorationColor: palette.accent,
                    decorationThickness: 1,
                  ),
                ),
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Container(
                  width: 2,
                  height: 30,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  color: palette.accent,
                ),
              ),
              TextSpan(text: shown.substring(split)),
              if (ghost.isNotEmpty)
                TextSpan(
                  text: ghost,
                  style: const TextStyle(color: Color(0x47FFFFFF)),
                ),
            ],
          ),
          maxLines: 1,
          softWrap: false,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 30,
            fontWeight: FontWeight.w300,
            letterSpacing: -0.3,
          ),
        ),
      ),
    );
  }

  Widget _buildSuggestions() {
    final typed = text.trim().toLowerCase();
    return SingleChildScrollView(
      // New letters bring new candidates, best first, so start from there.
      key: ValueKey(composing),
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: 4,
        children: [
          for (var i = 0; i < chips.length; i++) _buildSuggestion(i, typed),
        ],
      ),
    );
  }

  Widget _buildSuggestion(int index, String typed) {
    final label = chips[index].label;
    final isSelected = selectedRow < 0 && selectedChip == index;
    final matched =
        composing.isEmpty &&
            typed.isNotEmpty &&
            label.toLowerCase().startsWith(typed)
        ? typed.length
        : 0;
    // OK on space picks the first candidate, so it stands out.
    final isNext = composing.isNotEmpty && index == 0;
    return _RevealWhenSelected(
      selected: isSelected,
      child: GestureDetector(
        onTap: () => onChipTapped(index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOut,
          height: 32,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: isSelected ? palette.selectedKey : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: label.substring(0, matched),
                  style: TextStyle(
                    color: isSelected
                        ? palette.textOnSelected
                        : const Color(0xF2FFFFFF),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                TextSpan(text: label.substring(matched)),
              ],
            ),
            style: TextStyle(
              color: isSelected
                  ? palette.textOnSelected
                  : isNext
                  ? palette.accentText
                  : composing.isEmpty
                  ? const Color(0x80FFFFFF)
                  : const Color(0xD1FFFFFF),
              fontSize: composing.isEmpty ? 15 : 20,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKeys() {
    const gridLeft = _rail + _columnGap;
    const actionLeft = gridLeft + 10 * _cell + 9 * _gap + _columnGap;
    final children = <Widget>[];

    // Rows are added top to bottom, so a popup, which opens upward, always
    // paints over the rows above it.
    for (var r = 0; r < layout.length; r++) {
      final top = r * (_row + _rowGap);
      children.add(
        Positioned(
          left: 0,
          top: top,
          width: _rail,
          height: _row,
          child: _buildCell(r, 0, _row),
        ),
      );

      var c = 1;
      while (c <= 10) {
        var span = 1;
        while (c + span <= 10 && layout[r][c + span] == layout[r][c]) {
          span++;
        }
        children.add(
          Positioned(
            left: gridLeft + (c - 1) * (_cell + _gap),
            top: top,
            width: span * _cell + (span - 1) * _gap,
            height: _row,
            child: _buildCell(r, c, _row),
          ),
        );
        c += span;
      }

      if (r == 0 || layout[r - 1][11] != layout[r][11]) {
        var span = 1;
        while (r + span < layout.length &&
            layout[r + span][11] == layout[r][11]) {
          span++;
        }
        final height = span * _row + (span - 1) * _rowGap;
        children.add(
          Positioned(
            left: actionLeft,
            top: top,
            width: _action,
            height: height,
            child: _buildCell(r, 11, height),
          ),
        );
      }
    }

    return SizedBox(
      width: _width,
      height: layout.length * _row + (layout.length - 1) * _rowGap,
      child: Stack(clipBehavior: Clip.none, children: children),
    );
  }

  Widget _buildPad() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: _rowGap,
      children: [
        for (var r = 0; r < layout.length; r++)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: _gap,
            children: [
              for (var c = 0; c < layout[r].length; c++)
                SizedBox(
                  width: _padCell,
                  height: _row,
                  child: _buildCell(r, c, _row),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildCell(int row, int col, double height) {
    final key = layout[row][col];
    final isSelected = key == _selectedKey;
    final isRail = !numberPad && col == 0;
    final hasAlternates = KeyboardLayouts.hasAlternates(key);

    Color fill = Colors.transparent;
    BoxBorder? border;
    if (key == activeMode) {
      fill = const Color(0x12FFFFFF);
    } else if (key == 'BACKSPACE' && !numberPad) {
      fill = _KeyboardPalette.functionKey;
    } else if (key == 'DONE' && !numberPad) {
      fill = palette.accent.withValues(alpha: 0.14);
      border = Border.all(color: palette.accent.withValues(alpha: 0.38));
    } else if (key == 'SPACE') {
      border = Border.all(color: const Color(0x1AFFFFFF));
    }

    return GestureDetector(
      onTap: () => onKeyTapped(row, col),
      onLongPress: hasAlternates || key == 'BACKSPACE'
          ? () => onKeyLongPressed(row, col)
          : null,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              curve: Curves.easeOut,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isSelected ? palette.selectedKey : fill,
                borderRadius: BorderRadius.circular(
                  isRail || key == 'SPACE' ? 12 : 14,
                ),
                border: isSelected ? null : border,
                boxShadow: isSelected ? palette.focusGlow : null,
              ),
              child: _buildContent(key, isSelected),
            ),
          ),
          if (hasAlternates)
            Positioned(
              bottom: 6,
              child: Container(
                width: 3,
                height: 3,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected
                      ? palette.textOnSelected.withValues(alpha: 0.4)
                      : const Color(0x3DFFFFFF),
                ),
              ),
            ),
          if (isSelected && alternateOptions != null && alternateOptions!.isNotEmpty)
            Positioned(
              bottom: height + 6,
              child: _AlternateCharacterPopup(
                options: alternateOptions!,
                selectedIndex: alternateIndex,
                palette: palette,
                onOptionTapped: onAlternateTapped,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildContent(String key, bool isSelected) {
    final strings = CustomKeyboard.strings;
    Color tone(Color idle) => isSelected ? palette.textOnSelected : idle;
    const iconColor = Color(0xB3FFFFFF);

    Widget stacked(IconData glyph, String label, Color idle, FontWeight weight) {
      if (numberPad) return Icon(glyph, size: 22, color: tone(idle));
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(glyph, size: 24, color: tone(idle)),
          const SizedBox(height: 8),
          Text(
            label,
            style: TextStyle(color: tone(idle), fontSize: 13, fontWeight: weight),
          ),
        ],
      );
    }

    Widget railLabel(String label) {
      final active = key == activeMode;
      return Text(
        label,
        style: TextStyle(
          color: tone(active ? Colors.white : _KeyboardPalette.textMuted),
          fontSize: 14,
          fontWeight: active || isSelected ? FontWeight.w600 : FontWeight.w500,
          letterSpacing: 0.3,
        ),
      );
    }

    switch (key) {
      case 'MODE_LOWER':
        return railLabel('abc');
      case 'MODE_UPPER':
        return railLabel('ABC');
      case 'MODE_NUM':
        return railLabel('123');
      case 'LANG':
        TextSpan side(String label, {required bool on}) => TextSpan(
          text: label,
          style: TextStyle(
            color: tone(on ? Colors.white : _KeyboardPalette.textMuted),
            fontWeight: on ? FontWeight.w600 : FontWeight.w400,
            fontSize: on ? 17 : 13,
          ),
        );
        return Text.rich(
          TextSpan(
            children: [
              side('中', on: composes),
              side(' / ', on: false),
              side('英', on: !composes),
            ],
          ),
        );
      case 'PHONE':
        return Icon(Icons.qr_code_2_rounded, size: 22, color: tone(iconColor));
      case 'MIC':
        return Icon(
          listening ? Icons.mic_rounded : Icons.mic_none_rounded,
          size: 22,
          color: tone(listening ? palette.accentText : iconColor),
        );
      case 'SPACE':
        return Text(
          strings.space,
          style: TextStyle(
            color: tone(_KeyboardPalette.textMuted),
            fontSize: 13,
            letterSpacing: 0.4,
          ),
        );
      case 'CURSORL':
        return Icon(Icons.chevron_left_rounded, size: 24, color: tone(iconColor));
      case 'CURSORR':
        return Icon(Icons.chevron_right_rounded, size: 24, color: tone(iconColor));
      case 'PASTE':
        return Icon(Icons.content_paste_rounded, size: 19, color: tone(iconColor));
      case 'BACKSPACE':
        return stacked(
          Icons.backspace_outlined,
          strings.delete,
          const Color(0xC7FFFFFF),
          FontWeight.w500,
        );
      case 'DONE':
        return stacked(doneIcon, doneLabel, palette.accentText, FontWeight.w600);
      default:
        return Text(
          key,
          style: TextStyle(
            color: tone(_KeyboardPalette.textPrimary),
            fontSize: 21,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
          ),
        );
    }
  }
}
