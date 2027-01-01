# Feature Specification: Cha0s Stream control server

**Feature Branch**: `dev` (feature folder `006-stream-control-server`)

**Created**: 2026-12-21

**Status**: Built 2026-12-21, seen on Linux. Cha0s Stream itself still has to read the new token file.

**Target release**: proposed: after 2.5, required before 3.0 (`docs/flutter-plan.md`)

**Input**: User decision 2026-12-20: the stream control server is in. Decided 2026-12-21: off by default, "Make it so that the token file is not created until the server is on. Also, move the token file into the actual app location instead of the user folder."

## Background

Cha0s Stream shows what Cascade is playing on stream, lets chat control it, and borrows Cascade's Jellyfin sign-in to look up song requests. It talks to a small server inside the classic app that only this computer can reach. The Flutter app has none, so switching to it breaks the stream.

The contract, as the classic app has it (`desktop/main.js`) and Stream uses it (`listener.js`). Everything stays the same except where the token file is, which needs a small change in Stream (see Clarifications):

| Request | Answer |
|---|---|
| Address | `127.0.0.1`, port 47847 |
| Every request | Header `X-Cascade-Token`, equal to the contents of the token file (64 lowercase hex characters, readable only by the user). Otherwise 401 `{ok: false, error}` |
| `GET /cascade/status` | `{ok: true, app: "Cascade", version}` |
| `GET /cascade/now-playing` | `{title, artist, album, trackId, artItemId, artImageTag, durationMs, positionMs, isPlaying}`; before anything has played, `title` and `artist` are null and `isPlaying` is false |
| `GET /cascade/jellyfin` | `{ok: true, url, token, userId}`, or 404 when not signed in |
| `POST /cascade/control` | `{action}`, one of `playpause`, `next`, `prev`; `{ok: true}`, or 400 for anything else |

Stream reads now-playing every 4 seconds and reads the token file on every request.

### Additions for Cha0s Control (2026-12-31)

Only the Flutter app has these. The contract above is unchanged, so Stream works with either app, and the classic app, in its last versions, gets none of them.

| Request | Answer |
|---|---|
| `GET /cascade/status` | also `can`, a list: `seek`, `volume`, `like`, `shuffle`, `repeat`, `cover`, `events`. The classic app has no `can` |
| `GET /cascade/now-playing` | also `volume` (0 to 100), `shuffle`, `repeat` (`off`, `all` or `one`), `liked` (songs only), `video: true` while a video is open, and `cover`, a name that changes with the picture |
| `GET /cascade/cover?of=NAME` | the picture itself, while NAME is still the one that shows, otherwise 404. Cascade fetches it, so the other app never needs the Jellyfin sign-in |
| `GET /cascade/events` | server-sent events: the whole now-playing report at once, then again on every change. Playing on is not a change; a jump in the song is. A comment line every 10 seconds shows it is still there |
| `POST /cascade/control` | also `play` and `pause`; `seek` with `by` or `to` in seconds; `volume` with `by` or `to` in percent; `like` and `shuffle`, which flip, or take `to: true` or `false`; `repeat`, which goes on to the next, or takes `to: "off"`, `"all"` or `"one"`. 409 with an `error` when there is no song for it |

The sign-in has a switch of its own, "Let Cha0s Stream use your Jellyfin sign-in". With it off, `/cascade/jellyfin` answers 404 as if signed out. It starts off, except for someone who had the server on before that switch existed.

The classic app writes the token to `~/.cascade-control-token` at every launch, for everyone. The Flutter app does not use that file.

**What is sensitive**: `/cascade/jellyfin` gives a full Jellyfin sign-in to any program that runs as the same person and can read the token file. The classic app does this for everyone, all the time, without saying so. Most people do not use Cha0s Stream.

## Clarifications

### Session 2026-12-21

- Q: On or off by default? → A: Off.
- Q: When is the token file made? → A: Only once the server is turned on.
- Q: Where does it live? → A: In Cascade's own data folder, not the home folder.
- Consequence: Cha0s Stream only looks in the home folder today, so it needs a change in its own repository (`listener.js`, `cascadeAuthHeaders`): read the Flutter app's file first, and when that is missing or refused, the classic app's. The two apps have different tokens and only one of them can hold the port, so Stream has to try the other file on a 401.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Stream keeps working after the switch (Priority: P1)

A streamer turns on Cha0s Stream in Cascade's Integrations settings. Stream finds Cascade without any setup, shows the song and its cover, and chat commands pause and skip.

**Why this priority**: it is the whole feature.

**Independent Test**: with a Cha0s Stream that knows the new token location and the classic app closed: turn the setting on, play a song, and check the overlay, cover, position, pause, skip and a song request.

**Acceptance Scenarios**:

1. **Given** the setting on and a song playing, **When** Stream asks, **Then** it gets the song, its ids, length, current position and whether it is playing.
2. **Given** a control request, **Then** Cascade does it as if its own button was pressed.
3. **Given** someone signed in to a server, **Then** Stream can borrow that session; after switching accounts it gets the new one, and after signing out it gets 404.
4. **Given** the classic app is used instead, **Then** the same Cha0s Stream still works with it.

---

### User Story 2 - Off unless wanted, and safe when on (Priority: P1)

Someone who has never heard of Cha0s Stream has no server running. A web page open in a browser cannot use it when it is on.

**Why this priority**: it hands out a sign-in, so it must be a choice and it must be closed to everything else.

**Independent Test**: on a new profile, nothing listens on the port. Turned on, a request without the token, or with a wrong one, gets 401 on every route; a request from another computer gets no answer.

**Acceptance Scenarios**:

1. **Given** a new install, **Then** the setting is off, nothing listens and there is no token file.
2. **Given** the setting is turned on, **Then** the token file is made in Cascade's data folder. **When** it is turned off, **Then** the server stops at once and the file is removed.
3. **Given** the setting, **Then** its text says that Cha0s Stream on this computer can see what plays, control it and use the Jellyfin sign-in.

### Edge Cases

- The classic app is open too and holds the port: Settings says another app is using it, and Cascade takes over by itself within a minute of the port being free.
- The token file is missing, empty or damaged: a new one is written, readable only by the user. If it cannot be written, the server does not start and Settings says why.
- Local mode: now-playing works with empty ids, and `/cascade/jellyfin` answers 404.
- Offline Mode: now-playing and control work; the session is still given, since Stream makes its own connection.
- Radio: the length is null.
- A video is playing: it is reported like a song and the controls act on it.
- A Waterfall guest: control follows the same rule as Cascade's own buttons.
- Linux Flatpak: the app's data folder is a different one there (under `~/.var/app`), so Stream has to look in both. No extra sandbox permission is needed, which the home folder would have required.
- The classic app's old file in the home folder is left alone: the classic app may still be in use.
- An oversized or unfinished request is refused without using much memory.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The server MUST follow the contract above exactly: address, port, header, routes, field names and status codes.
- **FR-002**: It MUST listen on this computer only, never on the network.
- **FR-003**: It MUST check the token before looking at anything else in a request, on every route.
- **FR-004**: It MUST be a setting in Integrations, off by default, on Windows, macOS and Linux only.
- **FR-005**: When someone switches from the classic app, the setting MUST start off. The release notes MUST tell Cha0s Stream users to turn it on.
- **FR-006**: Settings MUST show whether it is running, or why not.
- **FR-007**: The position MUST be current when asked, not from the last track change.
- **FR-008**: The Jellyfin session MUST only be held in memory and MUST NOT be written to the log or the token file.
- **FR-009**: Requests MUST be limited in size and time, and a bad one MUST NOT disturb playback.
- **FR-010**: The token file MUST be made only when the server is turned on, in Cascade's data folder, readable only by the user, and removed when it is turned off. Nothing MUST be written to the home folder.
- **FR-011**: The README's description of what the app shares MUST name this integration.

### Key Entities

- **Control token**: belongs to the Flutter app, made when the server is turned on. Cha0s Stream reads it. The classic app has its own.
- **Now playing report**: the song, its ids, position, length and state at the moment of the request.

## Success Criteria *(mandatory)*

- **SC-001**: Cha0s Stream works with either app with no setup beyond the one setting.
- **SC-002**: The reported position is within 1 second of what is playing.
- **SC-003**: With the setting off, nothing listens on the port and no token file exists.
- **SC-004**: Every request without the right token is refused, on every route.
- **SC-005**: Two hours of Stream asking every 4 seconds causes no audible gap and no growth in memory.

## Assumptions

- Off by default differs from the classic app on purpose, because of the sign-in it hands out.
- Removing the token when the server is turned off was not asked for. It follows from the file only existing while it is needed, and it means a token copied earlier stops working.
- The change in Cha0s Stream lands first, so nobody's stream breaks. The classic app is not changed: it has no switch to tie its file to, and it goes away with 3.0.
- Volume, seeking and push updates were out of scope, since Stream does not ask for them; they came with Cha0s Control (see Additions). Queue changes still are.
- Giving Stream a limited sign-in of its own instead of Cascade's would be better, but needs a change in Stream, so it is left for later.
