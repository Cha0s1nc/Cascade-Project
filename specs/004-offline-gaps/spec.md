# Feature Specification: Offline gaps

**Feature Branch**: `dev` (feature folder `004-offline-gaps`)

**Created**: 2026-12-21

**Status**: Built 2026-12-21, seen on Linux against jellyfin12 (plays, likes, storage limit, saved lyrics). Video resume points and the held plays prompt are tested, not seen running.

**Target release**: proposed: User Stories 1 and 2 in 2.5, the rest after it

**Input**: User description: "Spec out everything else that needs to be built." This one: what Offline Mode in Flutter still lacks next to the classic app: the storage limit, held plays, video resume points and saved lyrics.

## Background

Downloads and Offline Mode work in Flutter. The rules below were ported from the classic app with their tests (`flutter/lib/core/offline_index.dart`, `offline_sync.dart`), but nothing in the app uses them yet:

- **Storage limit**: `overStorageLimit` exists, there is no setting, and nothing checks it. It matters more since whole shows can be downloaded.
- **Held plays**: plays made offline are only sent when the server's history has not changed meanwhile. Otherwise they are held, and nothing in Flutter shows that or lets anyone decide, so they stay held forever.
- **Video resume points**: stopping a film offline tries to tell the server, fails, and the position is lost.
- **Lyrics**: a downloaded song shows no lyrics offline.

**A bug this must fix**: in `_syncOffline` (`flutter/lib/core/library.dart`), if the server refuses one play partway through (a song deleted since, for example), the whole catch-up stops. The plays already sent stay on the list, and because they changed the server's history, everything left is then held for good. The classic app drops a play the server can never accept and removes each one as it lands.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Nothing done offline is lost or counted twice (Priority: P1)

Someone listens and watches on a flight. Back online, their plays, likes and positions reach the server once each. If something was played elsewhere on the account meanwhile, Cascade asks what to do with the offline plays instead of keeping them silently.

**Why this priority**: it is the only gap that loses or damages someone's data.

**Independent Test**: offline, play three songs, like one and stop a film halfway. Go online: all of it is on the server, once. Repeat, playing a song from another device before going online: the plays wait and Downloads says so.

**Acceptance Scenarios**:

1. **Given** plays made offline and an unchanged history on the server, **When** Cascade is back online, **Then** each play is sent once, oldest first, with the time it happened.
2. **Given** one play is for an item the server no longer has, **Then** that one is dropped and the rest are still sent.
3. **Given** the connection drops partway through sending, **Then** the plays already accepted are not sent again.
4. **Given** something was played elsewhere meanwhile, **Then** the offline plays are held and Downloads says how many and why, with Add to history and Discard.
5. **Given** a film or episode stopped offline, **Then** its position is kept, offline Continue Watching uses it, and it reaches the server when back online unless the server's own is newer.
6. **Given** an episode finished offline, **Then** it is marked watched, offline at once and on the server later.

---

### User Story 2 - A limit on storage (Priority: P1)

Someone sets downloads to at most 50 GB. Cascade stops before going over, says so, and goes on when they raise the limit or remove something.

**Why this priority**: one click now downloads a whole show, and followed shows keep adding episodes.

**Independent Test**: set the smallest limit with some downloads present and download a film that does not fit: it is refused with the reason, nothing already downloaded is touched, and raising the limit starts it.

**Acceptance Scenarios**:

1. **Given** a limit, **When** the next download would go past it, **Then** it waits, the Downloads page says the limit is reached, and smaller waiting items that fit may still come in.
2. **Given** a download whose size is not known beforehand, **When** it passes the limit while coming in, **Then** it stops and its partial file is removed.
3. **Given** the limit is raised, or downloads are removed, **Then** what was waiting goes on by itself.
4. **Given** a limit set below what is already downloaded, **Then** nothing is deleted and no new download starts.
5. **Given** the Downloads page, **Then** it shows space used, the limit and what is free on the disk.

---

### User Story 3 - Lyrics offline (Priority: P2)

A downloaded song shows its lyrics offline, word by word when it had them that way.

**Why this priority**: lyrics are the main reason to open Now Playing, and offline it is empty.

**Independent Test**: download an album, turn on Offline Mode, play it: the same lyrics show as online, with their source and credits.

**Acceptance Scenarios**:

1. **Given** a song is downloaded, **Then** its lyrics are looked up the way playback would and saved with it.
2. **Given** Offline Mode, **When** it plays, **Then** the saved lyrics show with their timing, source label and credit.
3. **Given** lyrics from Spicy Lyrics saved longer ago than their terms allow, **Then** they no longer show, and are asked for again or dropped the next time Cascade is online.
4. **Given** songs downloaded before this feature, **Then** their lyrics are filled in gradually while online.
5. **Given** a song has no lyrics anywhere, **Then** nothing is saved and it is not asked for again at every launch.

### Edge Cases

- Two accounts on one computer: held plays, and positions belong to the account that made them, and are never sent with another account's sign-in.
- The same film watched offline here and online on a phone: the later position wins, as `updateToSend` already decides.
- The server goes away in the middle of a film streamed from it: the stop position is kept like an offline one.
- Do not report playback is on: nothing is queued or sent.
- A followed show hits the limit: its episodes wait, and the page names the show.
- A lyrics source is slow or down during a big download: the songs still finish; lyrics are filled in later.
- Only from your server is on: saved lyrics come only from the server too.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Each offline play MUST leave the list as soon as the server accepts it, and be saved to disk before the next is sent.
- **FR-002**: A play the server can never accept (gone or invalid) MUST be dropped; any other failure MUST keep it and stop there.
- **FR-003**: A failure while sending plays MUST NOT stop likes and positions from being sent, and the other way around.
- **FR-004**: The Downloads page MUST show held plays with their count, the reason, Add to history (sends them with their real times) and Discard (asks first).
- **FR-005**: Stopping a video with no server MUST queue its position, or mark it watched past the point the app already counts as watched.
- **FR-006**: The offline catalog MUST show queued positions, watched marks and likes at once.
- **FR-007**: The storage limit MUST offer No limit, 5, 10, 25, 50, 100, 250 and 500 GB, stored under the classic app's key `downloadLimitGB` and carried over when switching apps. No limit is the default.
- **FR-008**: The limit MUST be checked before a download with the best size known and again while it comes in.
- **FR-009**: Reaching the limit MUST NOT remove anything or count as a failed download; it waits.
- **FR-010**: Lyrics MUST be saved with their source, timing and credit, at most two lookups at a time, never while offline and never delaying the songs.
- **FR-011**: Spicy Lyrics saved offline MUST keep the existing expiry rule, checked when shown and refreshed when online.
- **FR-012**: The saved catalog MUST stay readable by the classic app until 3.0, so switching back loses nothing.

### Key Entities

- **Offline play**: item, account, time. Waiting, or held for a decision.
- **Offline change**: a like, watched mark or position, with when it was made.
- **Saved lyrics**: lines with timing, source, credit, when saved and when they expire.
- **Storage limit**: one number per computer, applied to each account's own downloads.

## Success Criteria *(mandatory)*

- **SC-001**: After 20 offline plays, likes and stops, the server holds each exactly once, including when the connection is cut twice while sending.
- **SC-002**: No offline play stays held without the Downloads page saying so.
- **SC-003**: With a limit set, an account's downloads never take more than the limit once a download has ended, unless they already did when it was set.
- **SC-004**: Every song that shows lyrics online from a source allowed to be saved shows the same lyrics offline.
- **SC-005**: Downloading a 500 song library takes no more than 5 percent longer than without lyrics.

## Assumptions

- As in the classic app, the limit is one setting and counts the media files of the signed-in account, not covers or subtitles. Two accounts can therefore each fill it. Counting all accounts together would mean reading every account's catalog; add it if shared computers turn out to matter.
- Choosing Add to history accepts that recently played order on the server may interleave with what was played elsewhere.
- Video thumbnails, a smaller quality for music downloads and downloading on a schedule are out of scope.
- The rules are already ported and tested; this is mostly wiring, screens and the catch-up fix, so it needs no server or plugin change.
