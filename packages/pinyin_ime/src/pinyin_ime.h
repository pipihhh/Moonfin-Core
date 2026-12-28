// Plain C surface over the pinyin decoder, for dart:ffi.
#ifndef MOONFIN_PINYIN_IME_H_
#define MOONFIN_PINYIN_IME_H_

#include <stdint.h>

#define PINYIN_EXPORT __attribute__((visibility("default"))) __attribute__((used))

#ifdef __cplusplus
extern "C" {
#endif

PINYIN_EXPORT int32_t pinyin_open(const char* system_dict, const char* user_dict);
PINYIN_EXPORT void pinyin_close(void);

// Decodes `spelling` and returns how many candidates it has. Choices already
// made stay as long as the letters behind them do.
PINYIN_EXPORT int32_t pinyin_search(const char* spelling, int32_t length);

// Fixes candidate `index` and returns how many candidates the rest has.
PINYIN_EXPORT int32_t pinyin_choose(int32_t index);

// Undoes the last pinyin_choose and returns how many candidates there are.
PINYIN_EXPORT int32_t pinyin_undo_choice(void);

// Writes candidate `index` as UTF-16 and returns its length, 0 when it has none.
PINYIN_EXPORT int32_t pinyin_candidate(int32_t index, uint16_t* out, int32_t capacity);

// How many characters the choices so far have fixed.
PINYIN_EXPORT int32_t pinyin_fixed_length(void);

// Where syllable `index` starts in the spelling. The syllable count itself
// gives the end of the last one.
PINYIN_EXPORT int32_t pinyin_syllable_start(int32_t index);

PINYIN_EXPORT void pinyin_reset(void);

// Writes what the user dictionary learned to disk.
PINYIN_EXPORT void pinyin_flush(void);

#ifdef __cplusplus
}
#endif

#endif  // MOONFIN_PINYIN_IME_H_
