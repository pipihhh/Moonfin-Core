#include "pinyin_ime.h"

#include "engine/pinyinime.h"

using namespace ime_pinyin;

int32_t pinyin_open(const char* system_dict, const char* user_dict) {
  return im_open_decoder(system_dict, user_dict) ? 1 : 0;
}

void pinyin_close(void) { im_close_decoder(); }

int32_t pinyin_search(const char* spelling, int32_t length) {
  if (spelling == nullptr || length <= 0) return 0;
  return static_cast<int32_t>(im_search(spelling, static_cast<size_t>(length)));
}

int32_t pinyin_choose(int32_t index) {
  return index < 0 ? 0 : static_cast<int32_t>(im_choose(static_cast<size_t>(index)));
}

int32_t pinyin_undo_choice(void) {
  return static_cast<int32_t>(im_cancel_last_choice());
}

int32_t pinyin_candidate(int32_t index, uint16_t* out, int32_t capacity) {
  if (index < 0 || out == nullptr || capacity <= 1) return 0;
  if (im_get_candidate(static_cast<size_t>(index), reinterpret_cast<char16*>(out),
                       static_cast<size_t>(capacity)) == nullptr) {
    return 0;
  }
  int32_t length = 0;
  while (length < capacity && out[length] != 0) length++;
  return length;
}

int32_t pinyin_fixed_length(void) {
  return static_cast<int32_t>(im_get_fixed_len());
}

int32_t pinyin_syllable_start(int32_t index) {
  const uint16* starts = nullptr;
  const size_t count = im_get_spl_start_pos(starts);
  if (index < 0 || starts == nullptr || static_cast<size_t>(index) > count) return -1;
  return starts[index];
}

void pinyin_reset(void) { im_reset_search(); }

void pinyin_flush(void) { im_flush_cache(); }
