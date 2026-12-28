# pinyin_ime

Turns pinyin into Chinese characters on the device, with no network. The TV
keyboard uses it for its Chinese mode.

- `src/engine/` and `assets/dict_pinyin.dat` come from the Android Open Source
  Project's PinyinIME by way of
  [metasequoiaime/Google-PinyinIME-Rev](https://github.com/metasequoiaime/Google-PinyinIME-Rev)
  at `865ae2729ad764bfc326da772800a6f0168cbdab`, under the Apache License 2.0
  (`src/engine/LICENSE`). Changes from that revision:
  - Include paths, since the headers and sources share one folder here.
  - `matrixsearch.cpp` and `matrixsearch.h`: fixes for asserts and out of bounds
    writes that typing could reach.
    - Repeated words are removed in a buffer of their own, which is large enough
      for every match, and no longer writes before the list.
    - After a pick or its undo, letters that no longer decode are left
      undecoded, and candidates follow the new syllable split.
    - A word with no decoding path can still be picked.
    - A row no word reaches no longer keeps the fixed mark of an earlier input.
  - `userdict.cpp`: relearning a word no longer corrupts the total frequency.
- `src/pinyin_ime.*` is the C surface dart:ffi calls.
- The engine is one global decoder, so an app opens one `PinyinEngine`.

Only Android builds the native library. `PinyinEngine.open` returns null
everywhere else.
