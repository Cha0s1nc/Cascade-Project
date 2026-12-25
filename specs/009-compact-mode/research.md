# Research: Compact Mode

## Knowing the resize is over

- **Decision**: act on `onWindowResized` on macOS and Windows; on Linux, on 600 ms without an `onWindowResize`.
- **Rationale**: `window_manager` 0.5.2 sends `resized` at the end of a drag on macOS and Windows only. The app's own size changes do not send it, so they never cause the prompt.
- **Alternatives considered**: a timer everywhere. It would ask while someone holds the edge still.
- **Limit**: on Linux, holding the edge still for 600 ms can bring the prompt early.

## Asking once per shrink

- **Decision**: a small state machine: armed while the window is roomy, asks once when it comes to rest small, armed again only after being roomy. A window that starts small starts unarmed.

## Returning to the size before the shrink

- **Decision**: remember the bounds each time the window comes to rest at or above the threshold. Entering from the prompt returns to those; entering from the button returns to the current bounds.

## Card layout

- **Decision**: one pure function from window height and open card to card positions. Cards are 38 px edges; the open card needs 140 px of body or it does not open. The player is 148 tall with a card open and 120 without.
- **Tucking order**: closed cards go first, from the one nearest the player; the chosen card goes last.
- **Opening in a short window**: the window grows to fit the card, as the MiniPlayer's size button did.
- **Alternatives considered**: animating real heights. Every frame would lay the lyrics out again; sliding fixed-height cards over each other does not.

## Shades

- **Decision**: take hue and chroma from the cover as Now Playing's accent does, and four Oklab lightness steps, darkest at the player in dark mode, lightest there in light mode. Steps are chosen so every text color passes 4.5:1 and a test checks it over all hues.
- **Without a cover or its colors**: four steps between the theme's own panel and hover surfaces.
