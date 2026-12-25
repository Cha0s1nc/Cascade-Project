# Feature Specification: Miniplayer

**Feature Branch**: `dev` (feature folder `008-miniplayer`)

**Created**: 2026-12-21

**Status**: Replaced by Compact mode (specs/009-compact-mode) on 2026-12-25. Was built 2026-12-21 and seen on Linux.

**Target release**: proposed: after 2.5, required before 3.0

**Input**: User description: "Spec out everything else that needs to be built." This one: finishing the miniplayer to match the classic app's.

## Background

Flutter's miniplayer (`MiniplayerView`, `flutter/lib/ui/panels.dart`) shrinks the main window to a 420 by 112 strip with the cover, title, previous, play, next and a progress line. The classic app's (`desktop/miniplayer.html`) has three sizes, lyrics, Up Next, seeking, volume and more.

**One window or two.** `PARITY.md` lists "not a second window as on the desktop" as the gap. This spec recommends **keeping one window**, for two reasons:

- The classic app minimizes its main window whenever the miniplayer opens, so people only ever see one of them anyway. What they would miss is the content, not the second window.
- Flutter's support for several windows is still experimental in the version Cascade uses, and its source says not to use it in released apps. The other way is an outside package that runs a second copy of the app and passes messages between them.

What one window must get right is coming back: today the app's screens are replaced while the miniplayer shows, so returning has to bring back the same page and place.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Full control from a small window (Priority: P1)

While working, someone keeps Cascade as a small window on top. They can pause, skip, seek, change the volume and like the song without opening the app.

**Why this priority**: today's strip can only pause and skip.

**Independent Test**: open the miniplayer and do each action with the mouse, then with the keyboard. Then return: the app is on the same page, at the same scroll position, in the same place on screen.

**Acceptance Scenarios**:

1. **Given** a song, **Then** the miniplayer shows cover, title, artist, time gone and left, and has previous, play, next, like, seek and volume.
2. **Given** the pointer over the window, **When** the wheel turns, **Then** the volume changes and shows its percentage for a moment.
3. **Given** the miniplayer, **When** the cover or the title is clicked, Escape is pressed or the return button is used, **Then** the full window comes back as it was: page, scroll, open panel, size and position.
4. **Given** a live radio channel, **Then** LIVE shows in place of the seek bar.
5. **Given** a title too long to fit, **Then** it scrolls, or stays cut with a tooltip when motion is reduced.

---

### User Story 2 - Three sizes (Priority: P2)

One button steps the window through a strip, the cover, and the cover with lyrics or Up Next under it. Dragging the bottom edge does the same.

**Why this priority**: it is what makes the classic miniplayer liked, but the strip is useful without it.

**Independent Test**: step through the sizes and back, drag between them, close and reopen: the last size is used.

**Acceptance Scenarios**:

1. **Given** any size, **When** the size button is pressed, **Then** the window goes strip, cover, cover with panel, and back to strip.
2. **Given** the largest size, **Then** Lyrics follows the song word by word, and a click on a line seeks there.
3. **Given** the largest size, **Then** Up Next lists the coming songs with shuffle, repeat and auto-mix, and a click plays that song.
4. **Given** growing would push the window off the screen, **Then** it moves to stay fully visible.

---

### User Story 3 - It stays where it was put (Priority: P2)

The miniplayer opens where it was last, at its last size, above other windows.

**Why this priority**: placing it again every time defeats the purpose.

**Independent Test**: move it to a second screen's corner, return, open it again: same corner. Unplug that screen and open it: it is fully visible on the one left.

**Acceptance Scenarios**:

1. **Given** a saved position, **When** the miniplayer opens, **Then** it is there, and the full window's own position is not affected.
2. **Given** the app is quit from the miniplayer, **When** it starts again, **Then** the full window opens at its own size and place.

### Edge Cases

- The full window is maximized or full screen when the miniplayer opens: it leaves that state first and goes back to it on return.
- A Mac in full screen: the miniplayer opens on the desktop it came from.
- Closing the miniplayer with the system's close button returns to the full window and does not quit.
- Linux on Wayland: apps cannot place themselves or stay on top there. The miniplayer still opens and works, and does not promise what the system refuses.
- A dialog is open or a video is playing: the button is greyed. Videos have their own corner window.
- The queue ends or the person signs out while it is open: it shows Nothing playing with a way back.
- A Waterfall guest: greyed controls follow the same rule as in the full window.
- An update or a message that needs an answer arrives: it waits until the full window is back, except playback errors, which show in the miniplayer.
- The interface size setting does not scale the strip, as today; the lyrics text in the panel follows the lyrics size setting within the width.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The miniplayer MUST stay the app's own window, changed in shape, unless `/speckit-clarify` decides otherwise.
- **FR-002**: Returning MUST restore the page, scroll position, open panel, window size, position and maximized or full screen state.
- **FR-003**: The width MUST be fixed and the height free between the strip and the tallest size; which layout shows MUST depend only on the size.
- **FR-004**: The last height MUST be kept under the classic app's key `miniplayerHeight`, and the position under a key of its own.
- **FR-005**: Lyrics, Up Next, like, seek, volume, shuffle, repeat and auto-mix MUST be the app's own parts and state, not a second copy of them.
- **FR-006**: The credit that lyrics sources require MUST show with the lyrics here too.
- **FR-007**: The window MUST stay on top where the system allows it.
- **FR-008**: Every control MUST be labeled and work by keyboard, with the same keys as the full window.
- **FR-009**: With Reduce motion on, size changes MUST be immediate and titles MUST NOT scroll.
- **FR-010**: While the miniplayer shows, the full window's screens MUST NOT keep drawing.
- **FR-011**: Volume and time numbers MUST use the rolling numbers the player bar has.
- **FR-012**: On the Mac, the traffic lights MUST show only while the pointer is over the window.
- **FR-013**: It MUST be offered on Windows, macOS and Linux, not on phones.

### Key Entities

- **Miniplayer layout**: strip, cover, or cover with panel, decided by the window's size.
- **Miniplayer placement**: last height and position, checked against the screens present.
- **Return point**: what the full window goes back to.

## Success Criteria *(mandatory)*

- **SC-001**: Every action in User Stories 1 and 2 works without returning to the full window.
- **SC-002**: The change to and from the miniplayer takes under half a second and never interrupts the music.
- **SC-003**: Returning lands on the same page and scroll position every time in 20 tries across Home, an album, a long song list and Now Playing.
- **SC-004**: With a song playing, the strip uses no more processor time than the full window does with the same song.

## Assumptions

- The classic app's sizes (300 wide, 100 to 900 tall) are the starting point; the strip may stay wider if it reads better.
- If a real second window is wanted later, everything here except FR-001 and FR-002 carries over.
- Skins, a transparent window and a tray or menu bar player are out of scope.
