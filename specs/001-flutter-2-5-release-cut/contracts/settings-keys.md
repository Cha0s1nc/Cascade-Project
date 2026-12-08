# Contract: settings keys

Keys Flutter reads or writes for 2.5. "Shared" means Electron uses the same key with the same meaning, so the Electron import and Switch back carry it unchanged (Principle I). Flutter's shared_preferences adds its own `flutter.` prefix on disk; the names below are the logical keys.

| Key | Where | Shared | Value | Notes |
| --- | --- | --- | --- | --- |
| `nowPlayingLayout` | prefs | no (Electron has no such key; checked 2026-12-07) | `under`, `focus`; `bar` read as `under` | not carried by the import or Switch back |
| `presets` | prefs | yes | list of `cascade-preset` v1 objects | port of `presets.ts` |
| `uiFont` | prefs | yes | a bundled family name | port of `font.ts` |
| `lyricStyle` | prefs | yes | JSON text of the changed knobs | server style layers over it, never rewrites it; Switch back also writes Electron's `lyricStyleDefaultsSeen` as the tuning revision shown here, so the classic app does not ask about knobs set here. Flutter's `lyricWeight` and `lyricLetterSpacing` are not Electron knobs and are dropped there |
| `spicyOverrides` | prefs, per account | no (new) | `{ <itemId>: { spicyId?, offsetMs } }` | joins the per-account set in `core/accounts.dart` |
| SpicyLyrics key | secret store | yes in meaning (Electron keeps it in its own safe storage) | string | one per computer; the handover brings Electron's `spicyLyricsKey` into the secret store when there is none, and Switch back writes it into `spicyLyricsKey` when the classic app has none |
| `lyricsTranslationEnabled` | prefs | yes | bool | translation on or off entirely (`renderer.js` 8608) |
| `lyricsTranslateOn` | prefs | yes | bool | whether translations show under lines (`renderer.js` 8606) |
| `appleTranslationEnabled`, `appleTranslationMozillaChosen` | prefs | yes | bool; list of language codes | Mac only: Apple engine on, or Mozilla chosen over it (`renderer.js` 8610, 8613) |
| Translation models | `<app data>/translation-models/` | no | files | same manifest and SHA-256 pins as Electron |
| Translation cache | `<app data>/` file | no | `[key, text, at][]` | `translation-cache.ts` rules |

Before adding any key not marked "new", grep `desktop/renderer.js` and `desktop/main.js` for Electron's exact name and use it.
