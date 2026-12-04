# Contract: native translation (bergamot via dart:ffi)

The only native surface 2.5 adds on Windows and Linux (and macOS arm64 if that build works). Kept to a small C wrapper over bergamot-translator 0.4.9 so the Dart side never touches C++ types.

## Library

- Built from source in CI by `flutter/native/bergamot/` (CMake), pinned to bergamot-translator 0.4.9, the version Electron vendors as WASM.
- Shipped beside the app: `cascade_translate.dll` (Windows), `libcascade_translate.so` (Linux, in the tarball's `lib/`), `libcascade_translate.dylib` (macOS, inside the bundle's Frameworks) if built.
- Loaded lazily the first time Translate is pressed. A failed load hides Translate and is logged; it never crashes the app.

## C functions

```c
// Load one language's model from a verified folder. Returns a handle or NULL.
void *ct_load(const char *model_dir, const char *config_yaml);

// Translate a batch of lines into English. Lines in and out are UTF-8 and
// newline-free; returns a malloc'd array of `count` strings or NULL on failure.
char **ct_translate(void *handle, const char **lines, int count);

// Free what ct_translate returned.
void ct_free_result(char **result, int count);

// Unload a model.
void ct_unload(void *handle);
```

## Dart side

- `lib/engine/translator.dart` binds these four with dart:ffi and runs `ct_translate` on a background isolate so the UI never waits on it.
- `lib/core/lyric_translation.dart` decides what to translate (ported from `lyric-translation.ts` and `translation-models.ts`, language detection from the existing `core/language.dart`), uses the cache, and calls the engine. Its tests use a fake engine; only the quickstart exercises the real library.

## Mac

- Apple Translation (macOS 26+) through a method channel from the Mac runner's Swift (`translate(lines, from) -> lines`), ported from CascadeKit's Translation. Same `lyric_translation.dart` decides when to call it; on a Mac the Apple engine is preferred, as in Electron.
