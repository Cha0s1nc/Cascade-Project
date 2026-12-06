# Contract: native translation (bergamot via dart:ffi)

The only native surface 2.5 adds on Windows and Linux (and macOS arm64 if that build works). Kept to a small C wrapper over bergamot-translator 0.4.9 so the Dart side never touches C++ types.

## Library

- Built from source in CI by `flutter/native/bergamot/` (CMake), pinned to bergamot-translator 0.4.9, the version Electron vendors as WASM.
- Shipped beside the app: `cascade_translate.dll` (Windows), `libcascade_translate.so` (Linux, in the tarball's `lib/`), `libcascade_translate.dylib` (macOS, inside the bundle's Frameworks) if built.
- Loaded lazily the first time Translate is pressed. A failed load hides Translate and is logged; it never crashes the app.

## C functions

```c
// Load one language's model. config_yaml is its bergamot config with absolute
// paths into the verified folder (bergamotConfig in translation_models.dart).
// Returns a handle or NULL.
void *ct_load(const char *config_yaml);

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
- `lib/core/lyric_translation.dart` decides what to translate (ported from `lyric-translation.ts` and `translation-models.ts`). `LyricTranslator` in `lib/engine/translator.dart` picks the engine, downloads the model, uses the cache and asks line by line from the playhead (the desktop's `ensureLyricsTranslation` and `translateLines`). Its tests use a fake engine; one more test runs the real library when `CASCADE_TRANSLATE_LIB` and `CASCADE_TRANSLATE_MODELS` point at a build and a downloaded model.
- One line per `ct_translate` call, as the desktop does, so one line's context never bleeds into the next.

## Mac

- Apple Translation (macOS 26+) through a method channel from the Mac runner's Swift (`translate(lines, from) -> lines`), ported from CascadeKit's Translation. Same `lyric_translation.dart` decides when to call it; on a Mac the Apple engine is preferred, as in Electron.
