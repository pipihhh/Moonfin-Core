/// The web has no dart:ffi, so it never gets an engine.
class PinyinEngine {
  PinyinEngine._();

  static Future<PinyinEngine?> open() async => null;

  String get composing => '';
  bool get isComposing => false;
  List<String> get candidates => const [];
  bool type(String letter) => false;
  void backspace() {}
  String? choose(int index) => null;
  void reset() {}
}
