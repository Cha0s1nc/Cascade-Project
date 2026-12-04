# Contract: settings keys

Keys Flutter reads or writes for 2.5. "Shared" means Electron uses the same key with the same meaning, so the Electron import and Switch back carry it unchanged (Principle I). Flutter's shared_preferences adds its own `flutter.` prefix on disk; the names below are the logical keys.

| Key | Where | Shared | Value | Notes |
| --- | --- | --- | --- | --- |
| `nowPlayingLayout` | prefs | yes | `under`, `focus`; `bar` read as `under` | Flutter stops offering `bar`; deliberate difference |
| `presets` | prefs | yes | list of `cascade-preset` v1 objects | port of `presets.ts` |
| `uiFont` | prefs | yes | a bundled family name | port of `font.ts` |
| `lyricStyle` | prefs | yes | existing | server style layers over it, never rewrites it |
| `spicyOverrides` | prefs, per account | no (new) | `{ <itemId>: { spicyId?, offsetMs } }` | joins the per-account set in `core/accounts.dart` |
| SpicyLyrics key | secret store | yes in meaning (Electron keeps it in its own safe storage) | string | one per computer; the import does not copy it, as Electron's import does not copy secrets other than the token |
| `lyricsTranslationEnabled` | prefs | yes | bool | translation on or off entirely (`renderer.js` 8608) |
| `lyricsTranslateOn` | prefs | yes | bool | whether translations show under lines (`renderer.js` 8606) |
| `appleTranslationEnabled`, `appleTranslationMozillaChosen` | prefs | yes | bool | Mac only: Apple engine on, or Mozilla chosen over it (`renderer.js` 8610, 8613) |
| Translation models | `<app data>/translation-models/` | no | files | same manifest and SHA-256 pins as Electron |
| Translation cache | `<app data>/` file | no | `[key, text, at][]` | `translation-cache.ts` rules |

Before adding any key not marked "new", grep `desktop/renderer.js` and `desktop/main.js` for Electron's exact name and use it.
