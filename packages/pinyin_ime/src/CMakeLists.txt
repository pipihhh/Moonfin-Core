cmake_minimum_required(VERSION 3.10)
project(pinyin_ime LANGUAGES CXX)

file(GLOB ENGINE_SOURCES CONFIGURE_DEPENDS "engine/*.cpp")
add_library(pinyin_ime SHARED pinyin_ime.cpp ${ENGINE_SOURCES})

target_compile_features(pinyin_ime PRIVATE cxx_std_17)
set_target_properties(pinyin_ime PROPERTIES CXX_VISIBILITY_PRESET hidden)
# Vendored code, so its warnings aren't ours to act on.
target_compile_options(pinyin_ime PRIVATE -w -O2)

if(ANDROID)
  # Android 15 devices can use 16 KB pages.
  target_link_options(pinyin_ime PRIVATE "-Wl,-z,max-page-size=16384")
endif()
