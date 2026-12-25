# Tasks: Compact Mode

**Input**: [plan.md](plan.md), [spec.md](spec.md), [research.md](research.md), [data-model.md](data-model.md)

## Phase 1: Foundation

- [X] T001 Rename `flutter/lib/ui/miniplayer.dart` to `compact_mode.dart` and its test, with their symbols, in `main.dart`, `title_bar.dart` and `panels.dart`
- [X] T002 Card layout, shades and when to ask in `flutter/lib/core/compact.dart`, tested in `flutter/test/core/compact_test.dart`
- [X] T003 Settings `compactCard`, `compactPinned`, `compactPrompt` in `flutter/lib/core/settings.dart`

## Phase 2: User Story 2, the cascade (P1)

- [X] T004 [US2] Free width, last size, growing and shrinking in `flutter/lib/ui/compact_mode.dart`
- [X] T005 [US2] Player, cards, slide and tint in `flutter/lib/ui/compact_mode.dart`; `QueuePanel` without its heading in `now_playing.dart`
- [X] T006 [US2] Library card in `flutter/lib/ui/compact_library.dart`
- [X] T007 [US2] Pin in `flutter/lib/ui/compact_mode.dart`
- [X] T008 [US2] Widget tests at every size, light and dark, in `flutter/test/compact_mode_test.dart`

## Phase 3: User Story 1, the prompt (P1)

- [X] T009 [US1] Watch the window and ask, with "Don't ask again", in `flutter/lib/ui/compact_mode.dart`
- [X] T010 [US1] The switch, and the narrow choice's new name, in `flutter/lib/ui/style_menu.dart`
- [X] T011 [US1] Tests: asked once, not while small at start, not over a dialog, return size

## Phase 4: User Story 3, by hand and back (P2)

- [X] T012 [US3] The player bar button in `flutter/lib/ui/panels.dart`; return to the size before the shrink

## Phase 5: Finish

- [X] T013 `flutter analyze` and `flutter test`
- [X] T014 Look at it running, and show Jon (SC-005)
- [X] T015 `flutter/PARITY.md`, `specs/008-miniplayer/spec.md` status, `CHANGELOG.md`

**Order**: T001 to T003 first; Phase 2 before Phase 3; T012 needs T009.
