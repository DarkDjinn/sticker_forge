# Animated WebP encoder (Milestone 6).
#
# WhatsApp animated stickers must be animated WebP; Android has no platform
# API for that (Bitmap.compress is single-frame only), so we build libwebp
# from source and expose WebPAnimEncoder through a small JNI wrapper.
# The libwebp version is pinned by URL + SHA256 — bumping it is a two-line
# edit here and nowhere else.
cmake_minimum_required(VERSION 3.22)
project(animated_webp_encoder C)

include(FetchContent)

# Build only the libraries — none of libwebp's command-line tools.
set(WEBP_BUILD_ANIM_UTILS OFF CACHE BOOL "" FORCE)
set(WEBP_BUILD_CWEBP OFF CACHE BOOL "" FORCE)
set(WEBP_BUILD_DWEBP OFF CACHE BOOL "" FORCE)
set(WEBP_BUILD_GIF2WEBP OFF CACHE BOOL "" FORCE)
set(WEBP_BUILD_IMG2WEBP OFF CACHE BOOL "" FORCE)
set(WEBP_BUILD_VWEBP OFF CACHE BOOL "" FORCE)
set(WEBP_BUILD_WEBPINFO OFF CACHE BOOL "" FORCE)
set(WEBP_BUILD_WEBPMUX OFF CACHE BOOL "" FORCE)
set(WEBP_BUILD_EXTRAS OFF CACHE BOOL "" FORCE)
set(WEBP_BUILD_LIBWEBPMUX ON CACHE BOOL "" FORCE)

FetchContent_Declare(
  libwebp
  URL https://github.com/webmproject/libwebp/archive/refs/tags/v1.6.0.tar.gz
  URL_HASH SHA256=93a852c2b3efafee3723efd4636de855b46f9fe1efddd607e1f42f60fc8f2136
)
FetchContent_MakeAvailable(libwebp)

add_library(animated_webp_encoder SHARED animated_webp_encoder.c)

target_include_directories(animated_webp_encoder PRIVATE ${libwebp_SOURCE_DIR}/src)
target_link_libraries(animated_webp_encoder PRIVATE webp libwebpmux)
