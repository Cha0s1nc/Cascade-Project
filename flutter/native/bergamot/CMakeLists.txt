# The offline lyric translator (bergamot, Mozilla's Firefox Translations engine)
# built as one shared library with a four-function C API for dart:ffi.
#
#   cmake -S flutter/native/bergamot -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
#   cmake --build build --target cascade_translate
#
# With CMake 4, set CMAKE_POLICY_VERSION_MINIMUM=3.5 in the environment: the
# pinned tree and the pcre2 it builds on x86 declare older minimums.
#
# Pass -DFETCHCONTENT_SOURCE_DIR_BERGAMOT=<checkout> to build from a local clone
# (with its submodules) instead of fetching.
cmake_minimum_required(VERSION 3.16)
project(cascade_translate CXX C)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
# bergamot builds with the static C runtime (/MT) on Windows; the wrapper
# matches it. Safe in a DLL: what it allocates, ct_free_result frees here.
set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded)

include(FetchContent)
# Pinned: main as of May 2024 (the 0.4.9 the desktop's WASM build ships; the
# repository has no tag past v0.4.5).
FetchContent_Declare(bergamot
  GIT_REPOSITORY https://github.com/browsermt/bergamot-translator.git
  GIT_TAG 9271618ebbdc5d21ac4dc4df9e72beb7ce644774
  GIT_SUBMODULES_RECURSE ON)

set(COMPILE_WASM OFF CACHE BOOL "" FORCE)
set(USE_WASM_COMPATIBLE_SOURCE OFF CACHE BOOL "" FORCE)
set(COMPILE_TESTS OFF CACHE BOOL "" FORCE)
set(COMPILE_UNIT_TESTS OFF CACHE BOOL "" FORCE)
set(USE_STATIC_LIBS ON CACHE BOOL "" FORCE)
set(SSPLIT_COMPILE_LIBRARY_ONLY ON CACHE BOOL "" FORCE)
set(GIT_SUBMODULE OFF CACHE BOOL "" FORCE)
# x86 (Windows, Linux): ruy for the float matrix code instead of a BLAS (no
# MKL), code for any x86-64 CPU from about 2009 (intgemm picks AVX2 or AVX-512
# at run time; marian's default would tune for the build machine), and
# ssplit's own pcre2. A Mac has Accelerate, ruy and the system's pcre2.
if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|AMD64|amd64)$")
  set(USE_MKL OFF CACHE BOOL "" FORCE)
  set(USE_RUY ON CACHE BOOL "" FORCE)
  set(USE_RUY_SGEMM ON CACHE BOOL "" FORCE)
  set(BUILD_ARCH x86-64-v2 CACHE STRING "" FORCE)
  set(SSPLIT_USE_INTERNAL_PCRE2 ON CACHE BOOL "" FORCE)
endif()
FetchContent_MakeAvailable(bergamot)

# Fixes the pinned tree needs on current compilers, applied in place (each is
# a no-op once done), since the upstream fixes never reached this commit.
function(ct_patch file from to)
  set(f ${bergamot_SOURCE_DIR}/3rd_party/marian-dev/src/3rd_party/${file})
  file(READ ${f} old)
  string(REPLACE "${from}" "${to}" new "${old}")
  if(NOT new STREQUAL old)
    file(WRITE ${f} "${new}")
  endif()
endfunction()
# Clang 21 rejects sentencepiece's out-of-range enum constexpr (a hard error
# now, no flag turns it off); const is what it meant. marian links the trainer.
ct_patch(sentencepiece/src/trainer_interface.cc
  "constexpr unicode_script::ScriptType kAnyType" "const unicode_script::ScriptType kAnyType")
# zlib took every Mac for classic Mac OS and defined fdopen away; zlib 1.2.12
# dropped TARGET_OS_MAC from this test for that reason.
ct_patch(zlib/zutil.h "#if defined(MACOS) || defined(TARGET_OS_MAC)" "#if defined(MACOS)")
# marian builds with -Werror (/WX on MSVC), and every newer compiler finds a new warning. On MSVC
# it is the "#pragma GCC" in prod_blas.h (C4068); the later /WX- wins.
if(MSVC)
  target_compile_options(marian PRIVATE /WX-)
else()
  target_compile_options(marian PRIVATE -Wno-error)
endif()

# ssplit links its downloaded pcre2 as "pcre2-8.lib", but pcre2's MSVC build names it pcre2-8-static.lib,
# and without PCRE2_STATIC the headers ask for the DLL's __imp_ symbols.
if(MSVC AND TARGET ssplit)
  target_compile_definitions(ssplit PRIVATE PCRE2_STATIC)
  foreach(prop LINK_LIBRARIES INTERFACE_LINK_LIBRARIES)
    get_target_property(libs ssplit ${prop})
    if(libs)
      string(REPLACE "/pcre2-8.lib" "/pcre2-8-static.lib" libs "${libs}")
      set_target_properties(ssplit PROPERTIES ${prop} "${libs}")
    endif()
  endforeach()
endif()

add_library(cascade_translate SHARED cascade_translate.cpp)
target_link_libraries(cascade_translate PRIVATE bergamot-translator)
set_target_properties(cascade_translate PROPERTIES CXX_VISIBILITY_PRESET hidden)
