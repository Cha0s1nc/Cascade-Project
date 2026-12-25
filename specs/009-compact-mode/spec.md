# Feature Specification: Compact Mode

**Feature Branch**: `dev` (feature folder `009-compact-mode`, no branch of its own)

**Created**: 2026-12-25

**Status**: Built 2026-12-25 to the direction Jon chose, seen on macOS with demo data. Not yet seen on Windows or Linux.

**Input**: User description: "A revamped Compact mode as a switchable mode that replaces the MiniPlayer. When the user scales the window past a certain size, it prompts 'Would you like to go into Compact mode?' with the subtext 'This mode will hide some tabs, controls, and is more suitable for smaller display modes (like a MiniPlayer)'. Jon wants to go his own route for a MiniPlayer instead of following the norm, and wants a hand in how it looks."

## Background

- Today's MiniPlayer (`specs/008-miniplayer`) is the app's own window reshaped to a fixed 320 wide, with a strip, a cover and a cover with lyrics or Up Next. It opens only from a button and follows what other players do.
- Making the full window smaller never leads there. Under 900 wide the sidebar folds away and the player bar keeps its essentials, and the window stops at 640 by 520 (times the interface size), or 420 by 520 with the phone layout.
- The Style menu already calls that narrow desktop layout "Compact". Two things cannot share the name.

## Clarifications

### Session 2026-12-25

- Q: Which direction should the look take? → A: The cascade: player on top, Lyrics, Up Next and Library as overlapping cards tinted from the cover.
- Q: When does it ask? → A: Under 720 wide, once per shrink, with "Don't ask again".
- Q: Does it stay on top? → A: A pin button, off at first.
- Q: How small does it go? → A: Free width from 320 up. As it gets shorter the cards tuck under the player one by one, down to a 120 px strip.
- Q: What does the Library card hold? → A: A search field, then recently played, playlists and favorites; a click plays it in place.
- Q: How strong is the tint? → A: Stepped: player and cards each take their own shade of the cover's color, and shift with the song.
- Q: How do the cards move? → A: Like a deck: the order never changes, and the edges below the chosen card slide down in about 250 ms.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Shrink the window, get asked (Priority: P1)

Someone drags the window small. Once they let go, Cascade asks whether they want Compact mode. Yes changes the window into it; no leaves the window exactly as they sized it.

**Why this priority**: it is how people will find the mode.

**Independent Test**: drag the window below the threshold and let go. Answer yes, then return and repeat with no.

**Acceptance Scenarios**:

1. **Given** the full window, **When** it is made smaller than the threshold and the resize has stopped, **Then** a prompt shows "Would you like to go into Compact mode?" with "This mode will hide some tabs, controls, and is more suitable for smaller display modes (like a MiniPlayer)" under it.
2. **Given** the prompt, **When** the person says yes, **Then** Compact mode opens and the music does not stop.
3. **Given** the prompt, **When** the person says no or presses Escape, **Then** nothing changes and it does not ask again until the window has been larger than the threshold and is made small again.
4. **Given** the app starts with a window already under the threshold, **Then** it does not ask.
5. **Given** the prompt, **When** the window is made larger again without answering, **Then** the prompt goes away.

---

### User Story 2 - Use Cascade in a small window (Priority: P1)

In Compact mode the person plays, pauses, skips, seeks, changes the volume, likes the song, and reaches lyrics and Up Next, in a design that is Cascade's own.

**Why this priority**: it is the mode itself, and it must not do less than the MiniPlayer it replaces.

**Independent Test**: do each action with the mouse, then with the keyboard, at the smallest and a middling size.

**Acceptance Scenarios**:

1. **Given** Compact mode, **Then** it looks as chosen in FR-004.
2. **Given** a song, **Then** cover, title, artist, play, previous, next, seek, volume, like, lyrics and Up Next are all reachable without leaving the mode.
3. **Given** Compact mode, **When** the window is resized, **Then** the layout follows without overflowing, down to its smallest size.
4. **Given** a live radio channel, **Then** LIVE shows in place of the seek bar.

---

### User Story 3 - Switch by hand, and back (Priority: P2)

The mode is a switch, not only an answer to a prompt. The player bar button that opened the MiniPlayer turns Compact mode on, and one control in Compact mode turns it off.

**Why this priority**: people who said no, or who know what they want, need a way in, and everyone needs a way out.

**Independent Test**: from a scrolled album page, turn it on and off: same page, scroll position, window size and place.

**Acceptance Scenarios**:

1. **Given** the full window at any size, **When** the button is pressed, **Then** Compact mode opens without a prompt.
2. **Given** Compact mode, **When** it is turned off, **Then** the full window comes back with its page, scroll position, size, position and maximized or full screen state. If it was entered by shrinking, the size it returns to is the one before the shrink.
3. **Given** Compact mode was used before, **When** it opens again, **Then** it has its last size and place, kept fully on a screen that is present.

### Edge Cases

- The prompt never shows during the drag, over a playing video, over an open dialog, while signed out, or because the system resized the window (snapping, unplugging a screen, leaving full screen).
- Quitting from Compact mode: the next start opens the full window at its own size, never the compact size. This must agree with the window sizing fix landing on `dev` separately.
- The system's close button in Compact mode returns to the full window, as in the MiniPlayer.
- Interface size above 100%: the threshold follows it, so the prompt can always be reached before the window's own minimum.
- Linux on Wayland: placing the window and staying on top are not promised.
- The queue ends or the person signs out: Compact mode shows Nothing playing with a way back.
- Someone with a saved MiniPlayer size and place: they carry over where they still fit.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Compact mode MUST replace the MiniPlayer everywhere it is offered; there MUST NOT be both.
- **FR-002**: The prompt MUST use the exact title and subtext given above, and MUST be reachable and answerable by keyboard and read by screen readers.
- **FR-013**: On a Mac with a Touch Bar, Compact mode MUST show the Now Playing set only. Its down button MUST open the full window at its old size, grown to at least 1200x720, and its Lyrics button MUST turn the Lyrics card over. (Jon, 2026-12-25)
- **FR-014**: The pills and controls MUST fade out when nothing moves or is pressed for the Style menu's "Hide after" time, without anything moving, and come back on any movement, click or key. The song, its progress, the cards' names and the lyrics' credit stay. (Jon, 2026-12-25)
- **FR-003**: The prompt MUST show once the window is under 720 wide (times the interface size) and the resize has stopped, once per shrink, and MUST offer "Don't ask again". That choice MUST be kept and MUST be reversible in the Style menu, next to the narrow window choice.
- **FR-004**: Compact mode MUST be "the cascade": the player on top, and Lyrics, Up Next and Library as overlapping cards under it, tinted from the cover. A click on a card's edge MUST bring that card forward while the others stay visible as edges. The Home and Search pages, video and settings are hidden in this mode.
- **FR-004a**: The width MUST be free from 320 up. As the window gets shorter the cards MUST tuck under the player one at a time, ending in a 120 px strip with the player alone.
- **FR-004b**: The Library card MUST have a search field on top that finds songs, albums and playlists, and under it recently played, playlists and favorites. Choosing any of them MUST play it without leaving Compact mode. It has no deeper browsing.
- **FR-004c**: The player and each card MUST take a different step of the cover's color, darkest or lightest at the player, and change with the song. Without a cover they fall back to the theme's own steps.
- **FR-004d**: The cards MUST keep their order (Lyrics, Up Next, Library). Opening one slides the edges below it down in about 250 ms; edges above stay put. The open card MUST be remembered.
- **FR-005**: Compact mode MUST have a pin that keeps it above other windows. It MUST be off at first, and the choice MUST be remembered.
- **FR-006**: Turning the mode off MUST restore the full window as described in User Story 3.
- **FR-007**: Lyrics, Up Next, like, seek, volume, shuffle, repeat and auto-mix MUST be the app's own parts and state, not copies.
- **FR-008**: The Style menu's existing "Compact" choice for narrow windows MUST be renamed so that Compact means only this mode; its saved value MUST keep working.
- **FR-009**: With Reduce motion on, changes of size and layout MUST be immediate.
- **FR-010**: Text MUST keep 4.5:1 contrast in light and dark, over cover art and tints included.
- **FR-011**: The full window's screens MUST NOT keep drawing behind Compact mode.
- **FR-012**: It MUST be offered on Windows, macOS and Linux, not on phones.

### Key Entities

- **Compact placement**: the mode's last size and position.
- **Return point**: what the full window goes back to.
- **Prompt answer**: whether the person was already asked for this shrink, and any lasting choice.

## Success Criteria *(mandatory)*

- **SC-001**: Everything the MiniPlayer could do is possible in Compact mode, none of it more than two clicks away.
- **SC-002**: Going in or out takes under half a second and never interrupts the music.
- **SC-003**: Returning lands on the same page and scroll position in 20 of 20 tries.
- **SC-004**: The prompt appears at most once per shrink, and never while the person is still dragging.
- **SC-005**: Jon approves the look from the running app, not only from mockups.

## Assumptions

- "Past a certain size" means smaller than it.
- One window that changes shape, as decided in spec 008. A second window is out of scope.
- Swift (iOS, iPadOS, tvOS) and Electron are out of scope.
