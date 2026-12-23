# Feature Specification: Apple translations stored on the server

**Feature Branch**: `dev` (feature folder `002-server-apple-translations`)

**Created**: 2026-12-05

**Status**: Draft

**Target release**: 2.6 (after 2.5; nothing here ships in 2.5)

**Input**: User description: "A Mac running the Flutter Cascade app bulk-translates the whole Jellyfin library's foreign-language lyrics with Apple Translation and stores the results on the Jellyfin server through the CascadeServer plugin, so every client (Windows, Linux, Android, iOS) can show Apple-quality translations. Clients get a setting to prefer server-stored translations, falling back to the local bergamot models. Covers: server endpoint and per-track, per-language storage; the Mac bulk job (skip English via the detector, batch with TranslationSession.translations(from:), progress, resumable, keeps the Mac awake); which clients read it and how the preference setting works; translations never go to public services like LRCLIB. No translation model on the server itself."

## Background

2.5 translates lyrics on the device: Apple's Translation framework on macOS 26+ (`flutter/macos/Runner/Translation.swift`), and Mozilla's bergamot models through a native library everywhere else (`flutter/lib/engine/translator.dart`). Bergamot covers five languages (`ja`, `ko`, `zh-Hans`, `zh-Hant`, `es`) and its output is hit-or-miss. Apple covers nineteen and reads better, but only on a Mac.

Decided before this spec: the server does not run a translation model. The same Mozilla models on the server would give the same quality, and anything bigger is too heavy for the home server, which already runs under power caps for heat. Instead, a Mac does the translating once and the server keeps the results for everyone.

What the code does today, which this spec builds on:

- A lyric sheet's language comes from `translationLanguageFor` (`flutter/lib/core/lyric_translation.dart`): the whole sheet is read, Chinese script and Russian/Ukrainian are told apart, and only a language one of the engines takes is returned. English and anything unknown return null.
- Each line is planned before it is sent (`planSheet`): skipped (no foreign letters), sent whole, or only its foreign phrase sent. Repeated lines are translated once. What goes to the engine is the plan's text, and the local cache stores the answer under `engine|language|text`.
- The local cache (`flutter/lib/core/translation_cache.dart`) keeps an entry 25 days, the limit Cascade Server keeps SpicyLyrics lyrics under, because a translation is derived from the lyric text.
- Lyrics on screen can come from several places: SpicyLyrics through the plugin, the plugin's sidecar files, a user's own edited copy, Kugou, LRCLIB or Jellyfin. Two people can see slightly different text for the same song.

## Clarifications

### Session 2026-12-05

- Q: Who may save translations to the server? → A: Administrators plus users the owner picks in the plugin's config page (a list like the explicit-rating and animated-art editor lists).
- Q: Where does the bulk job read lyrics from, and how are SpicyLyrics-derived translations kept? → A: Server-held lyrics only (SpicyLyrics' terms, section 5, ban systematic extraction of the catalogue, even one track at a time). Entries are keyed by a hash of each line, never the line's text, so the server holds no SpicyLyrics text. Translations of lines that came from SpicyLyrics (saved while listening) are kept 25 days from the plugin's last fresh SpicyLyrics fetch of that song and renewed by each refetch (the terms, section 7, as read 2026-11-05: refetch or discard within 30 days). The terms do not address translations as such; this is the cautious reading.
- Q: Should a Mac also save its Apple translations while someone just listens? → A: Yes (FR-017), so songs the job cannot reach (SpicyLyrics-only lyrics, songs added since the last run) fill in through normal listening.
- Q: Do the iOS and tvOS apps read server translations in 2.6? → A: Yes, both in 2.6 (User Story 4, FR-023).
- Q: How does this square with constitution III (translation that can run on the device MUST run on the device)? → A: Amend III's wording with `/speckit-constitution` before `/speckit-plan`: translation runs on a device the user or the server owner controls, never on a third-party service.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Fill the server from a Mac (Priority: P1)

The server owner opens Cascade on a Mac, goes to Settings, Lyrics, and starts "Translate the library with Apple". The Mac works through every song on the server, finds the ones whose lyrics are in another language, translates them into English with Apple's on-device Translation, and saves the English to the server. The owner can watch the progress, pause it, quit, and pick it up later without redoing finished songs. The Mac stays awake while it runs.

**Why this priority**: nothing else in this spec has anything to show until the server holds translations.

**Independent Test**: on the Mac, against the jellyfin12 test server with a handful of Japanese, Spanish, French and English songs, start the job and let it finish; the server then holds English for the foreign songs and nothing for the English ones. Pause halfway on a second run, quit the app, reopen, resume: the songs already done are not translated again.

**Acceptance Scenarios**:

1. **Given** a Mac on macOS 26+ signed in as a server administrator or a user on the plugin's translation editor list, and a server whose Cascade Server plugin offers stored translations, **When** the owner starts the job, **Then** every song in the server's music libraries is checked, songs with no lyrics or English lyrics are skipped, and each foreign song's lines are translated and saved to the server.
2. **Given** a running job, **Then** the owner sees songs checked out of the total, songs translated, songs skipped by reason (no lyrics, English, language not installed on this Mac, language Apple cannot take), failures, and the song being worked on.
3. **Given** a running job, **When** the owner pauses it, quits the app, or the Mac loses the network, **Then** starting it again carries on and does not translate again any line the server already holds.
4. **Given** foreign songs in a language Apple supports but this Mac has not installed, **Then** those songs are skipped and the summary names the language and how many songs wait on it, with a way to open Language & Region to install it.
5. **Given** a running job, **Then** the Mac does not go to sleep on its own; once the job finishes, is paused or fails, the Mac may sleep again.
6. **Given** a song whose lyrics were edited after it was translated, **When** the job runs again, **Then** only the new or changed lines are translated, and the song's stored English matches its current lyrics.

---

### User Story 2 - Read stored translations on every Flutter client (Priority: P1)

A listener on Windows, Linux or Android presses Translate on a Japanese song. The English that shows is the Apple translation the server holds, not the bergamot one. Lines the server has nothing for are translated on the device as they are today.

**Why this priority**: this is the point of the feature: Apple quality where Apple does not run.

**Independent Test**: on winvm, with the server filled by Story 1, play a Japanese song with Translate on and the setting on: the lines match what the Mac produced. Turn the setting off: the lines come from bergamot. Edit one line of the song's lyrics: that line alone comes from bergamot.

**Acceptance Scenarios**:

1. **Given** the "Prefer translations from the server" setting on and a server that holds English for a song, **When** the sheet shows with Translate on, **Then** every line the server has English for shows it, and only the rest go to the local engine.
2. **Given** the setting off, **Then** the server is not asked for translations and the local engine does everything, as in 2.5.
3. **Given** a device with no local engine for the language (Android in 2.6, a Linux machine where bergamot will not load, any language bergamot lacks such as French), **When** the server holds English for the song, **Then** Translate is offered and shows the server's English; **When** it holds none, **Then** Translate behaves as it does today for that device.
4. **Given** a server without the plugin, or with a plugin too old to store translations, **Then** the setting is hidden and translation works exactly as in 2.5.
5. **Given** the lyrics on this device differ from the ones the Mac translated (another source, a user's own edit), **Then** lines whose text matches still get the server's English and the others are translated locally.

---

### User Story 3 - Translations stay private to the server (Priority: P1)

Nobody's lyrics or translations end up on a public service because of this feature.

**Why this priority**: a rule from the constitution (III, Say What Leaves the Machine), and translations of licensed lyrics are not ours to publish.

**Independent Test**: run the job and play translated songs with a network capture on the Mac and on winvm: the only hosts contacted for translations are the Jellyfin server; Apple's framework is used only for languages installed on the Mac.

**Acceptance Scenarios**:

1. **Given** any stored translation, **Then** neither the plugin nor any client sends it to LRCLIB, Kugou, SpicyLyrics or any other outside service, and no feature uploads it.
2. **Given** the job, **Then** lyric text goes only to Apple's on-device Translation for languages installed on the Mac, never to a web translation service.
3. **Given** a request for stored translations from someone not signed in to the server, **Then** it is refused.

---

### User Story 4 - Apple's own apps (Priority: P2)

The tvOS app, which has no Translation framework, shows the server's English when Translate is on. The iOS app keeps translating on the phone into the phone's language, and reads the server's English only when that language is English and the same setting is on.

**Why this priority**: tvOS has no translation at all today, so this is the only way it gets any; iOS gains English for languages not downloaded on the phone. It ships in 2.6 with the Flutter clients, after Stories 1 and 2, since it needs a filled server to show anything.

**Independent Test**: on the tvOS simulator against jellyfin12, play a translated Japanese song with Translate on: the server's English shows under the lines. On the iOS simulator set to English, the same song shows the server's English without the phone downloading a language.

**Acceptance Scenarios**:

1. **Given** tvOS and a server holding English for a song, **Then** Translate is offered and shows it.
2. **Given** iOS translating into English with the setting on, **Then** lines the server holds come from it and the rest from Apple on the phone, as today.
3. **Given** iOS with a device language other than English, **Then** nothing changes from today.
4. **Given** either Swift app, **Then** it only reads; saving stays with the Mac (FR-009, FR-017).

---

### Edge Cases

- A song moved or re-scanned in Jellyfin gets a new item id: its stored English is lost with the old id and the next job run translates it again. Entries for item ids no longer in the library are removed when the plugin's existing cleanup runs.
- A sheet where the detector says English but some lines are Japanese is skipped by the job, as the Translate button would skip it today.
- Two Macs run the job at once, or one runs it while a person translates the same song: the last save wins for a line; nothing is lost but work.
- A song with very many lines or very long lines: the server refuses anything past the same limits the local cache uses (4,000 characters a line), and the job reports that song as failed.
- Apple returns an error for one line: that line is left out and the song counts as partly done; the next run tries the missing line again.
- The language is removed from macOS mid-job: remaining songs in it are skipped as not installed.
- The Mac is on battery: the job still runs; the progress view says so, and it is the owner's call to pause.
- A client in offline mode cannot reach the server: local translation as in 2.5.
- Lyrics that came from SpicyLyrics: never read by the job (FR-010); saves made while listening expire as FR-016 says.

## Requirements *(mandatory)*

### Functional Requirements

**Server storage and endpoint (CascadeServer plugin, `server/`)**

- **FR-001**: The plugin MUST store, per song (Jellyfin item id) and per source language, a set of entries mapping a hash of a line's text, exactly as the client's line plan sends it and normalized the same way on every client, to its English, with the engine that made it (`apple`), when, and whether the line came from SpicyLyrics. The line's text itself MUST NOT be stored.
- **FR-002**: The plugin MUST let any signed-in user read a song's stored English for a language, in one request per song.
- **FR-003**: The plugin MUST let a translation editor (an administrator, or a user on a translation editor list in the plugin's config page, like the explicit-rating and animated-art lists) add or replace lines for a song and language, and remove a song's stored English (one language, or all), and MUST refuse writes from anyone else with a refusal the client shows as refused (constitution II). The Info route MUST tell each user whether they are a translation editor, as it does for the other edit lists.
- **FR-004**: Writes MUST be checked at the boundary: the item must be a song in the library, the language must be one Cascade translates, hashes MUST be well formed, and English MUST stay within the local cache's limit (4,000 characters), with an upper bound on lines per song.
- **FR-005**: The plugin MUST keep stored translations in its own data folder, never next to the music files.
- **FR-006**: The plugin MUST advertise the feature as a capability on its Info route, so clients only show the setting and only ask when the server supports it.
- **FR-007**: The plugin MUST be able to tell the job which songs already hold English for which language, without one request per song, so a resumed or repeated run skips finished songs quickly.
- **FR-008**: The plugin MUST NOT translate anything itself and MUST NOT send stored translations anywhere outside its own responses to signed-in users.

**The Mac bulk job (Flutter, macOS 26+)**

- **FR-009**: The job MUST be offered only on a Mac where Apple Translation works, to a translation editor (FR-003), on a server with the capability.
- **FR-010**: For each song, the job MUST read the lyrics the way the app does in server-only mode (the plugin's files and Jellyfin's own lyrics) and MUST NOT ask SpicyLyrics, Kugou or LRCLIB for anything (SpicyLyrics' terms, section 5, ban systematic extraction of their catalogue), MUST decide the language with the same detector the Translate button uses, and MUST skip songs with no lyrics, English lyrics or a language Apple cannot take.
- **FR-011**: The job MUST plan each sheet the same way as the Translate button (skip, whole line, foreign phrase; repeated lines once), so what it stores is exactly what a client looks up.
- **FR-012**: The job MUST translate only lines the server does not already hold, sending each song's missing lines to Apple as one batch of separate requests (one per line, so no line's context bleeds into another's), and MUST save each song before moving to the next.
- **FR-013**: The job MUST show progress (checked of total, translated, skipped by reason, failed, current song) and MUST let the owner pause and resume; closing Settings MUST NOT stop it.
- **FR-014**: The job MUST be resumable across pauses, app restarts and network loss, using what the server already holds as the record of what is done.
- **FR-015**: While running, the job MUST keep the Mac from sleeping on its own, and MUST release that as soon as it finishes, pauses or fails.
- **FR-016**: Translations of lines that came from SpicyLyrics (only saves made while listening, FR-017, since the job never reads SpicyLyrics) MUST be kept no longer than 25 days after the plugin's last fresh SpicyLyrics fetch of that song. Each fresh fetch of the song renews them; a song SpicyLyrics no longer answers for (a withdrawn sync) loses them when they run out. The same line saved from a non-SpicyLyrics source is not bound by this.
- **FR-017**: A Mac playing a song with Translate on, when the user is a translation editor (FR-003) and the setting is on, MUST save the lines it translated with Apple to the server, so normal listening fills the server too, including songs whose lyrics only SpicyLyrics has (bound by FR-016) and songs added since the last job run. It saves only lines the server did not already hold, and a failed save never shows as an error in the lyrics.

**Clients that read**

- **FR-018**: Flutter on Windows, Linux, macOS and Android MUST offer a "Prefer translations from the server" setting in Settings, Lyrics, shown only when the server has the capability, on by default, stored under one store key shared with the other apps (constitution I).
- **FR-019**: With the setting on and Translate on, the client MUST ask the server once per sheet for that song and language, use the server's English for every line it has, and send only the rest to the local engine.
- **FR-020**: Server answers MUST be cached on the device with the local cache's rules (25 days, the 5,000-line cap) under their own engine name, so the same song does not ask the server again on every play.
- **FR-021**: A device with no local engine for a language MUST still offer Translate when the server holds English for the song.
- **FR-022**: With the setting off, or the server unreachable, translation MUST behave exactly as in 2.5.
- **FR-023**: The tvOS and iOS apps MUST follow FR-018 to FR-022 in 2.6, with the same store key and the same line hashing as Flutter, iOS only when the phone translates into English. tvOS, which has no Translation framework, offers Translate only for songs the server holds English for.

**Privacy**

- **FR-024**: No client and no part of the plugin may send stored translations, or lyric text for translation, to LRCLIB, Kugou, SpicyLyrics, a web translation service or any other outside host. The README and website list of outside services needs no new entry, and the pull request MUST say so.

### Key Entities

- **Stored song translation**: a song (item id) and a source language key (`ja`, `fr`, `zh-Hant`...), holding line entries. Belongs to the server, readable by everyone signed in, written by translation editors (FR-003).
- **Line entry**: a hash of the source text as the line plan sends it (never the text), its English, the engine (`apple`), when it was made or last renewed, and whether the line came from SpicyLyrics (so FR-016 can apply).
- **Bulk job**: lives on one Mac. State: running, paused, finished; counts by outcome; the song being worked on. What is done is read back from the server, not kept only on the Mac.
- **Server translation preference**: one boolean per device, the "Prefer translations from the server" setting.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: After one full job run on the jellyfin12 test library, every song whose lyrics the detector calls Japanese, Korean, Chinese or Spanish, and whose language is installed on the Mac, holds English on the server.
- **SC-002**: Resuming a paused job translates no line the server already held (checked by counting Apple calls against new lines).
- **SC-003**: With the server filled, a Japanese song on winvm shows its English as soon as the lyrics show, without the "Loading…" a bergamot model load takes today.
- **SC-004**: An Android device, which has no local translation in 2.6, shows English for every song the server holds English for.
- **SC-005**: The tvOS app shows English for every song the server holds English for.
- **SC-006**: A network capture during a job and during playback on a client shows no host other than the Jellyfin server receiving lyric or translation text.
- **SC-007**: A second full run over an unchanged library finishes having translated nothing, and takes a small fraction of the first run's time.

## Assumptions

- The job runs inside the Flutter Mac app while it is open; it is not a background service or a server scheduled task.
- English is the only target, as in the Flutter app today. A per-user target language is out of scope.
- The job reads server-only lyrics so it never sends a library-wide burst of requests to Kugou, LRCLIB or SpicyLyrics, and never spends the owner's SpicyLyrics quota. Songs whose only lyrics are SpicyLyrics' get filled by FR-017 as people listen, or locally as today.
- Keying entries by a hash of the line text, not line number, is what lets a client with lyrics from another source, or after an edit, still use most of a song's English, without the server holding lyric text it may not keep. The hash is per line, not of a whole SpicyLyrics response: SpicyLyrics marks every response invisibly by key (terms, section 3), so whole responses can differ when nothing changed.
- The hash only has to match between Cascade's own apps; it is not a security boundary. The plan settles the hash and the text normalization (trim, Unicode NFC, whether invisible characters are dropped) and tests that Dart and Swift agree.
- Apple's batch call translates each request on its own, so batching does not change a line's output compared with one call per line; planning checks this against a sample before relying on it.
- Electron gets nothing from this spec (fixes only until 3.0).
- Constitution III currently says translation that can run on the device MUST run on the device. Reading English a Mac already made, from the owner's own server, sends no lyric text anywhere new. Decided: III is amended with `/speckit-constitution` before `/speckit-plan` (a PATCH-level clarification) so it reads as translation on a device the user or the server owner controls, never a third-party service. Planning is blocked until that lands.
