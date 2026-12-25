# Implementation Plan: Compact Mode

**Branch**: `dev` | **Date**: 2026-12-25 | **Spec**: [spec.md](spec.md)

**Based on**: dev at 5f0f9bb, plus uncommitted Now Playing More work by another session in the same checkout

## Summary

Turn the MiniPlayer into Compact mode: keep its window switching (one window, reshaped, with the full screens kept undrawn behind it), replace its three fixed layouts with the cascade (player on top, Lyrics, Up Next and Library as overlapping cards), and add the prompt that offers it when the window is made small.

## Technical Context

**Language/Version**: Dart, Flutter (as pinned in `flutter/`)

**Primary Dependencies**: `window_manager` 0.5.2, `shared_preferences`, both already in use. Nothing new.

**Storage**: settings keys, see [data-model.md](data-model.md)

**Testing**: `flutter analyze`, `flutter test`

**Target Platform**: Windows, macOS, Linux

**Project Type**: desktop app

**Performance Goals**: in or out under 0.5 s; 60 fps card slide; no more processor time than the full window

**Constraints**: 4.5:1 text contrast on every shade; music never interrupted

**Scale/Scope**: one screen, one dialog, one setting

## Constitution Check

- **I. One UI per platform family**: pass. Flutter only.
- **II. The server is the truth**: pass. Reads only, through `Library`'s existing calls; a failed read says so.
- **III. Say what leaves the machine**: pass. No new server.
- **IV. Tested logic**: pass. When to ask, where the cards sit and which shades they take live in `lib/core/compact.dart` with tests.
- **V. Simplicity and root causes**: pass, one exception below.
- **VI. Accessible and calm**: pass. Edges are labeled buttons, Reduce motion makes everything instant, contrast is tested.

## Project Structure

```text
flutter/lib/core/compact.dart          new: layout, shades, when to ask (pure)
flutter/lib/ui/compact_mode.dart       was miniplayer.dart: window switching, the cascade, the prompt
flutter/lib/ui/compact_library.dart    new: the Library card
flutter/lib/core/settings.dart         four settings
flutter/lib/ui/panels.dart             the player bar button
flutter/lib/ui/style_menu.dart         rename the narrow choice, add the prompt switch
flutter/lib/ui/title_bar.dart, main.dart   renamed symbols only
flutter/lib/ui/now_playing.dart        QueuePanel can leave out its heading
flutter/test/core/compact_test.dart    new
flutter/test/compact_mode_test.dart    was miniplayer_test.dart
```

## Working beside others

- The window sizing fix is expected in `title_bar.dart`, `main.dart` or the native runners. This plan changes only names there.
- The Now Playing More work has `now_playing.dart`, `common.dart`, `settings_panel.dart`, `tips.dart`, `widgets.dart` and two tests open. Only `now_playing.dart` is touched here, by one optional parameter. The prompt's switch goes in the Style menu beside "Narrow windows" instead of `settings_panel.dart`.

## Complexity Tracking

| Violation | Why Needed | Simpler Alternative Rejected Because |
|---|---|---|
| Reading a cover's colors is written a second time in `compact_mode.dart` (about 15 lines around the shared `extractTopColors` and its cache) | The first copy is private to `now_playing.dart`, which another session is editing | Moving it now would tangle the two changes. Fold them together once that work is committed. |
