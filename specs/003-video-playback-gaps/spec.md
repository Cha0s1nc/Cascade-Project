# Feature Specification: Video playback gaps

**Feature Branch**: `dev` (feature folder `003-video-playback-gaps`)

**Created**: 2026-12-21

**Status**: Built 2026-12-21, seen on Linux against jellyfin12. Not yet seen on Windows, macOS or Android.

**Target release**: proposed: User Story 1 in 2.5, the rest after it

**Input**: User description: "Spec out everything else that needs to be built." This one: a fallback when a video cannot play directly, subtitle files that sit beside the video on the server, and thumbnails on the seek bar.

## Background

The Flutter video player always asks for the original file (`flutter/lib/ui/video_player.dart`, `_start`). Three things follow from that:

- **The streaming quality setting does nothing for video.** Music asks the server how to play each song and gets a smaller stream when a cap is set (`resolveStream`, `flutter/lib/core/playback.dart`). Video never asks, so a 60 Mbps film over a slow connection buffers forever.
- **Nothing happens when the file cannot play.** An error is written to the log and the person sees a black picture.
- **Subtitle files beside the video on the server never show.** The player only finds subtitles inside the file. Downloads and Local mode already add theirs.

Thumbnails over the seek bar are new for the desktop: the classic app never had them. The iOS app does, with tested tile arithmetic in `apple/CascadeKit` that this feature can port.

**Known risk**: music avoids the server's segmented (HLS) streams because the player engine refused the one Jellyfin 12 sent ("Failed to recognize file format", noted in `playback.dart`). A converted video that can be seeked freely depends on that kind of stream. Planning must test it against the server first, because the answer decides how seeking works (see Assumptions).

## User Scenarios & Testing *(mandatory)*

### User Story 1 - A video that cannot play directly still plays (Priority: P1)

Someone away from home opens a large film. Their streaming quality is capped, so the server sends a smaller version and it plays. At home, a file this machine cannot open starts again as a converted stream by itself instead of leaving a black screen.

**Why this priority**: today the film simply does not play, and nothing on screen says why.

**Independent Test**: on the jellyfin12 test server, cap streaming quality below a film's bitrate and play it: the server's dashboard shows a conversion and the picture shows. Seek, pause, resume later: the position is right each time.

**Acceptance Scenarios**:

1. **Given** a streaming quality below the film's bitrate, **When** it is opened, **Then** the server's smaller version plays, starting at the resume point.
2. **Given** a file that fails to open or never shows a picture, **When** the original fails, **Then** the player asks once for a converted version from the same position and says it is doing so.
3. **Given** the converted version fails too, or the account may not convert video, **Then** the player says what went wrong and offers Try again and Close.
4. **Given** a converted video, **Then** seeking, chapters, Skip Intro, the time shown, resume points and next episode all match the original's timing.
5. **Given** a converted video is closed, or the next episode starts, **Then** the server stops converting it.
6. **Given** a cap at or above the film's bitrate, **Then** the original plays exactly as it does today.

---

### User Story 2 - Subtitle files on the server show in the picker (Priority: P2)

A film on the server has an English subtitle file beside it. It is listed with the ones inside the film and can be picked.

**Why this priority**: many libraries keep subtitles this way, and those people currently see none at all.

**Independent Test**: play a film with two subtitle files beside it: both are listed with their languages, and each shows at the right time.

**Acceptance Scenarios**:

1. **Given** a video with subtitle files on the server, **Then** each appears in the subtitle picker with its language and title, once.
2. **Given** a subtitle file in the system's language and none inside the video, **Then** it is chosen by the same rule as a subtitle inside the video.
3. **Given** a converted video, **Then** text subtitles still show and can be switched without restarting the video.
4. **Given** one subtitle file fails to load, **Then** the video and the other subtitles are not affected.

---

### User Story 3 - Thumbnails on the seek bar (Priority: P3)

Moving the pointer along the seek bar, or dragging it, shows a small picture of that moment above the time.

**Why this priority**: helpful for finding a scene, but the time and chapter name already show there.

**Independent Test**: on a film the server has made thumbnails for, hover the bar at a known scene: the picture is within one thumbnail interval of it. On a film without them, the bar looks as it does today.

**Acceptance Scenarios**:

1. **Given** a video the server has thumbnails for, **When** the pointer is over the seek bar, **Then** the picture for that time shows above the time and chapter.
2. **Given** a video without them, **Then** no empty box or error shows.
3. **Given** a thumbnail that has not arrived yet, **Then** the time shows at once and the picture follows.

### Edge Cases

- The connection drops mid-film: the player waits and goes on, or shows the same message as scenario 1.3. It must not quietly switch to a converted stream because of a network drop.
- Picture subtitles (Blu-ray, DVD) on a converted stream: the server can only burn them in, so picking one restarts the stream at the same position. The picker says so.
- The audio track is changed on a converted stream: the stream restarts at the same position with that track.
- A video with several versions (4K and 1080p): the thumbnails, subtitles and segments belong to the version that is playing.
- Downloaded and Local mode videos: never ask the server to convert, and work with no connection.
- Do not report playback is on: no reports, but the conversion is still stopped at the end.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Before playing a video from a server, the player MUST ask the server how to play it, sending the streaming quality setting and what this device can play.
- **FR-002**: The player MUST play the original whenever the setting allows it; conversion is only for a cap, a failure or a server that refuses direct play.
- **FR-003**: When the original fails, the player MUST try a converted version once per video, from the same position, and MUST NOT loop.
- **FR-004**: The player MUST tell a file it cannot play from a server it cannot reach, and only convert for the first.
- **FR-005**: Every position the app shows, saves or reports for a converted video MUST be in the original's timing.
- **FR-006**: The player MUST tell the server to stop converting on close, on next or previous episode, on a restart of the stream and on app exit, naming its own play session so no other device's conversion is stopped.
- **FR-007**: Reports MUST say whether the original or a converted version is playing.
- **FR-008**: Failures MUST show on screen in plain words with Try again and Close; the detail goes to the log.
- **FR-009**: Text subtitle files the server lists for a video MUST be offered in the picker, without repeating the ones inside the file.
- **FR-010**: The existing language rule MUST choose among all subtitles, wherever they come from.
- **FR-011**: Seek bar thumbnails MUST show when the server has them, using the smallest set wide enough for the box, and keep only a bounded number of tiles in memory.
- **FR-012**: Addresses the server returns for streams and subtitles MUST be used only when they point at the same server, as video downloads already require, so the sign-in never goes anywhere else.
- **FR-013**: The player's quality choice MUST be its own setting, Video streaming quality (see Assumptions).

### Key Entities

- **Playback decision**: original or converted, the play session, the chosen version of the video, and the offset between the stream's time and the video's.
- **Subtitle choice**: language, title, forced, text or picture, and where it comes from (inside the file, beside it on the server, saved with a download).
- **Thumbnail set**: a width, how many pictures a tile holds, and the interval between pictures.

## Success Criteria *(mandatory)*

- **SC-001**: With a cap below its bitrate, a film starts within 15 seconds on the test server and plays 10 minutes without stopping.
- **SC-002**: After 10 seeks in a converted film, the time shown is within 2 seconds of what is on screen.
- **SC-003**: No video ends in a black screen without a message.
- **SC-004**: After closing a converted video, the server has no conversion left running for this device within 10 seconds.
- **SC-005**: Every text subtitle file Jellyfin's own web player lists for a film is also listed in Cascade.
- **SC-006**: Videos that play today still start as fast as they do now, give or take half a second.

## Assumptions

- If the engine plays the server's segmented video stream, seeking is ordinary seeking and no offset is needed. If it does not, a converted stream is restarted at the new position on every seek and FR-005's offset does the work. The first planning task is to find out which.
- Video has its own quality setting (decided while building, 2026-12-21): music's steps end at 320 kbps, which no film survives.
- The engine plays and seeks the server's segmented stream, so no offset is needed. The segments must be TS: after a seek the engine discards every MP4 segment Jellyfin 12 sends.
- The server's own bitrate limit for remote connections still applies, so a film can be converted at Original.
- Making thumbnails is the server's job; Cascade only shows what exists.
- Thumbnails offline are out of scope.
- HDR handling, casting and a bitrate picker inside the player are out of scope.
- The API routes were checked against the test server's own API description (Jellyfin 12.3.0) on 2026-12-21. Supported 10.11 servers must be checked in planning.
