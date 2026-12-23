# Feature Specification: Metadata editor

**Feature Branch**: `dev` (feature folder `005-metadata-editor`)

**Created**: 2026-12-21

**Status**: Built 2026-12-21, tested against a stand-in server. Not yet saved to a real server: the test account is not an admin.

**Target release**: proposed: after 2.5, required before 3.0 (`docs/flutter-plan.md`)

**Input**: User description: "Same fields Jellyfin provides, per song/episode/series/movie."

## Background

Flutter has no metadata editor. The classic app's (`desktop/metadata-editor.html`) covers eight music fields. Jellyfin's own web editor covers far more and changes by item type; that field list, read from its source on 2026-12-21, is the target here.

Facts from the server's source and API description (10.11 and 12.3) that shape this spec:

- Saving replaces the whole record. A field left out of a save is **erased**, not kept, so an editor must load the full item, change only what was edited and send everything back.
- The server takes artists and album artists from the structured lists (`ArtistItems`, `AlbumArtists`) and **ignores** the plain text ones. The classic editor changes only the text ones, so its artist edits report "Saved" and do nothing.
- Some saves reach further than the item: changing a series', season's or album's parental rating or tags also changes its episodes or songs, locking a folder locks everything in it, and changing a series' episode order makes the server refresh the whole series and replace its metadata.
- Editing is for administrators only. The server refuses everyone else.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Fix a song or an album (Priority: P1)

An administrator sees a wrong artist and track number. They right-click the song, choose Edit metadata, correct the two fields and save. The new values show everywhere in Cascade straight away.

**Why this priority**: Cascade is a music app first, and wrong tags are the common case.

**Independent Test**: on jellyfin12, change a song's artist, album artist, genre and track number, save, and compare every field in Jellyfin's web editor before and after: only those four changed.

**Acceptance Scenarios**:

1. **Given** an administrator, **When** they choose Edit metadata on a song, album or artist, **Then** the editor opens with every field Jellyfin's own editor shows for that type, filled in.
2. **Given** a changed artist or album artist, **When** it is saved, **Then** the server really has the new artist.
3. **Given** a save, **Then** fields that were not touched keep their exact values, including ones the editor does not show.
4. **Given** the server refuses the save, **Then** the editor stays open with the edits and shows the reason.
5. **Given** a saved change, **Then** lists, pages, Now Playing and the queue show it without a restart.
6. **Given** someone who is not an administrator, **Then** Edit metadata is greyed with "Needs a Jellyfin admin account".

---

### User Story 2 - Fix a movie, series, season or episode (Priority: P1)

The same editor for video, with the fields that belong to each.

**Why this priority**: named by the user along with songs.

**Independent Test**: for one item of each type, open Cascade's editor and Jellyfin's side by side: the same fields are offered. Change one field of each kind (text, number, date, list, choice) and check it in Jellyfin.

**Acceptance Scenarios**:

1. **Given** a movie, series, season or episode, **Then** its editor shows the fields listed for it in FR-003.
2. **Given** a special (an episode of season 0), **Then** the fields for where it airs among the regular episodes show too.
3. **Given** a change that spreads to episodes or songs, or makes the server refresh a series, **When** Save is pressed, **Then** the editor says what else will change and asks first.
4. **Given** cast and crew, **Then** people can be added, removed, reordered, and given a role and a job.

---

### User Story 3 - Keep edits from being overwritten (Priority: P2)

After fixing an item, the administrator locks it, or single fields, so the next library scan does not undo the work.

**Why this priority**: without it, edits can disappear on the next refresh.

**Independent Test**: lock an item's name, change it, refresh metadata from the server's dashboard: the name stays.

**Acceptance Scenarios**:

1. **Given** the editor, **Then** the whole item or the single fields Jellyfin allows can be locked and unlocked.
2. **Given** an edit to a field that can be locked and is not, **Then** the editor offers to lock it, and does nothing by itself.

---

### User Story 4 - Artist edits work in the classic app too (Priority: P2)

Someone still on the classic app corrects a song's artist, and the server really has it afterwards.

**Why this priority**: it says "Saved" today and changes nothing. It is a small fix that shares its rule with this editor, so it is done alongside it (decided 2026-12-21).

**Independent Test**: in the classic app, change a song's artists and album artist, save, and read them back in Jellyfin's own editor. Then save a song without touching them: they are unchanged.

**Acceptance Scenarios**:

1. **Given** the classic editor, **When** artists or album artists are changed and saved, **Then** the server has the new ones.
2. **Given** an artist whose name holds a comma, **When** the song is saved without touching the artists, **Then** they are not split.

### Edge Cases

- The item was changed elsewhere since the editor opened: before saving, the editor compares with the server and asks which to keep.
- Closing with unsaved edits asks first. Closing without edits does not.
- Names containing a comma ("Tyler, The Creator"): artists, genres and other lists are edited one entry at a time, never as text split at commas.
- Dates and times are not shifted by the computer's time zone when saved untouched.
- An empty name cannot be saved.
- Offline Mode and Local mode: the entry is greyed with the reason.
- A field or choice from a newer server that Cascade does not know is kept as it was.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Edit metadata MUST be offered for songs, albums, artists, movies, series, seasons and episodes, from their menus and pages.
- **FR-002**: The editor MUST load the full item from the server when it opens, never use a copy from a list, and send back the whole item with only the edited fields changed.
- **FR-003**: The fields offered MUST match Jellyfin's own editor for the type:

| Fields | Song | Album | Artist | Movie | Series | Season | Episode |
|---|---|---|---|---|---|---|---|
| Title, sort title, date added, overview, tagline, release date, year | Yes | Yes | Yes | Yes | Yes | Yes | Yes |
| Community rating, parental rating, custom rating | Yes | Yes | Yes | Yes | Yes | Yes | Yes |
| Genres, studios, tags, people, external ids | Yes | Yes | Yes | Yes | Yes | Yes | Yes |
| Metadata language and country, locks | Yes | Yes | Yes | Yes | Yes | Yes | Yes |
| Artists, album artists | Yes | Yes | | | | | |
| Album | Yes | | | | | | |
| Track and disc number | Yes | | | | | | |
| Original title | | | | Yes | Yes | Yes | Yes |
| Original language | | | | Yes | Yes | | Yes |
| Critic rating | | | | Yes | | | |
| Original aspect ratio, 3D format | | | | Yes | | | Yes |
| Season number | | | | | | Yes | Yes |
| Episode number | | | | | | | Yes |
| Airs before and after (specials only) | | | | | | | Yes |
| Status, end date, air days, air time, runtime, episode order | | | | | Yes | | |

- **FR-004**: The file path MUST show, read only, when the server gives one.
- **FR-005**: Choices for ratings, languages, countries and external ids MUST come from the server for that item, not from a list built into Cascade.
- **FR-006**: Artist and album artist edits MUST be sent in the form the server applies.
- **FR-007**: A field the connected server's version does not have (original language on 10.11, for example) MUST be hidden.
- **FR-008**: Success MUST show only after the server accepted the save, and the editor MUST then read the item again and show what the server kept.
- **FR-009**: Changes that reach other items MUST be named and confirmed before saving.
- **FR-010**: The administrator check MUST be made when the entry is drawn and again when saving.
- **FR-011**: After a save, Cascade MUST refresh the item everywhere it is shown, including the saved catalog when it is downloaded.
- **FR-012**: Every field MUST be reachable by keyboard and labeled for screen readers; Escape closes, asking first when there are edits.
- **FR-013**: The classic app's editor MUST send artist and album artist edits the same way, and leave them exactly as loaded when they were not edited.

### Key Entities

- **Edited item**: the full record as loaded, the edits on top, and the type that decides which fields show.
- **Editor choices**: ratings, languages, countries and external id kinds the server offers for the item.
- **Locks**: the whole item, or any of name, overview, genres, cast, studios, tags, production locations, runtime and parental rating.

## Success Criteria *(mandatory)*

- **SC-001**: Opening and saving without edits changes nothing on the server for one item of each of the seven types.
- **SC-002**: Every field in FR-003 can be changed in Cascade and read back in Jellyfin's own editor.
- **SC-003**: Fixing a song's artist takes under 20 seconds from right-click to seeing it corrected.
- **SC-004**: No save reports success when the server did not keep the change.

## Assumptions

- One item at a time. Bulk editing was not asked for.
- Changing pictures, searching online for a match (Identify), playlists and collections are out of scope and can follow.
- The editor writes to Jellyfin only. Whether the server also writes tags or NFO files is the server's setting.
- It opens inside the app rather than in its own window, since Flutter's support for several windows is not ready for released apps.
- It works in the phone layout too, as one scrolling page.
- Artist items are included because albums and songs link to them; Jellyfin's editor treats them like other music items.
- The classic app gets only the artist fix (User Story 4), since Electron takes fixes and no new features.
