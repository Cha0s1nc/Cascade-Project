# Data Model: Compact Mode

| Key | Type | Default | Meaning |
|---|---|---|---|
| `miniplayerHeight` | int | 540 | Last height, 116 or more. The classic app's key, so a MiniPlayer size carries over. |
| `miniplayerX`, `miniplayerY` | double | beside the full window | Last place |
| `compactWidth` | double | 320 | Last width, 320 or more |
| `compactCard` | string | `lyrics` | Open card: `lyrics`, `queue` or `library` |
| `compactPinned` | bool | false | Stays above other windows |
| `compactPrompt` | bool | true | Ask when the window is made small |
| `narrowLayout` | string | `compact` | Unchanged value; its label becomes "Desktop" |

## States

- **Prompt**: armed (roomy) -> asked (small, at rest) -> armed (roomy again). Blocked while a dialog or video is open, signed out, maximized, full screen, or turned off.
- **Window**: full -> compact -> full, holding a return point (bounds, maximized, full screen, focus).
