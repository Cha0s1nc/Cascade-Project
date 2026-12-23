# Feature Specification: Simple and Advanced settings

**Feature Branch**: `dev` (feature folder `007-settings-simple-advanced`)

**Created**: 2026-12-21

**Status**: Built 2026-12-21 after the prototype (`docs/settings-simple-advanced-prototype.html`) was approved the same day. Seen on Linux in both layouts, dark, light and phone width. Not yet seen on Windows, the Mac or Android. Where the app differs from the prototype: "Translate to English" switches the translations themselves on (what Now Playing's Translate button does), since the prototype's switch only decides whether that button exists; Look's note has a Style button, because a phone has no paintbrush at the top; and the notice leaves out the SpicyLyrics key and proxy headers.

**Target release**: proposed: after 2.5

**Input**: User description: "Create 2 settings layouts. Simple (Break down each individual setting into more simpler categories for less advanced users - keep it simple) and Advanced (Current settings)". Decision 2026-12-20: prototype first.

## Background

Settings today has six tabs (Library, Playback, Lyrics, Integrations, Account, About) with around 45 settings, plus the Style menu's own five tabs. It suits people who like to tune things. Someone who only wants bigger text or a lower quality on the train has to know that one is in Style and the other under Playback.

Simple is a second way to look at the **same** settings. It is not a second set of values, and nothing behaves differently because of it.

### Proposed Simple layout (the starting point for the prototype)

| Page | What is on it | Where it is in Advanced |
|---|---|---|
| Your music | Which libraries show, Refresh, Use folders on this computer | Library |
| Sound | Streaming quality as Best, Balanced, Save data; Even out volume; Crossfade on or off; Output device; Sleep timer | Playback |
| Look | Light, dark or system; Interface size; Lyrics text size; Reduce motion | Style |
| Lyrics | Translate lyrics; Only from your server | Lyrics |
| Downloads | Offline Mode, Manage downloads, Video download quality, Remove watched episodes | Library |
| Account | Who is signed in, Add an account, Sign out, Discord status | Account, Integrations |
| Help | Check for updates, Keyboard shortcuts, Tips, Switch back to the classic app | About |

Only in Advanced: the equalizer, normalization mode, crossfade length and style, auto-mix, auto-skip, audio delay, lyrics source, translation models, Spicy Lyrics key, Waterfall relay, proxy headers, Quick Connect, server scan, Radio, beta updates, messages, benchmark, log, Do not report playback, and the rest of the Style menu.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - See it before it is built (Priority: P1)

The maintainer opens a clickable prototype of both layouts, tries them, and says what to change or approves it.

**Why this priority**: the grouping and the wording are the feature, and they are cheap to change in a prototype and expensive in the app.

**Independent Test**: the prototype opens in a browser on its own, shows every Simple page and the way between the two layouts at a wide and a phone width, and is approved or sent back with notes.

**Acceptance Scenarios**:

1. **Given** the prototype, **Then** every setting that exists today is in it, in Advanced, and the Simple ones are also in Simple.
2. **Given** notes from the maintainer, **Then** the prototype and the table above are updated before any app work starts.

---

### User Story 2 - Find a common setting quickly (Priority: P1)

Someone new to Cascade opens Settings and sees a short list of plainly named pages. They set lower quality for mobile data without meeting a bitrate.

**Why this priority**: the reason for the feature.

**Independent Test**: give three people who do not know Cascade five tasks (bigger lyrics, less data, turn on crossfade, download only, sign out) in Simple: each finds each one without help.

**Acceptance Scenarios**:

1. **Given** Simple, **Then** each page fits on a laptop screen without scrolling and each setting has one plain sentence.
2. **Given** a value set in Advanced that Simple has no word for, such as an odd quality step, **Then** Simple shows it as Custom and does not change it unless the person picks something else.
3. **Given** a setting that does not apply here (no movie library, Local mode, no Cascade Server), **Then** it is hidden or greyed by the same rule in both layouts.

---

### User Story 3 - Move between the two (Priority: P1)

One control in Settings switches layout. Nothing changes except what is shown, and Cascade remembers the choice.

**Why this priority**: without it, Simple would be a dead end.

**Independent Test**: change three settings in Simple, switch to Advanced and see the same values; switch back and restart: Simple again, same values.

**Acceptance Scenarios**:

1. **Given** either layout, **When** it is switched, **Then** the person lands on the page that matches where they were.
2. **Given** a link into Settings from elsewhere in the app (a tip, a message, the Offline row), **Then** it opens the right setting, in Advanced for that visit if Simple does not have it.
3. **Given** someone already using Cascade when this ships, **Then** they stay in Advanced. **Given** a new install, **Then** it starts in Simple.

### Edge Cases

- Someone in Simple has changed Advanced settings before: the page says "Some advanced settings are changed" with a way to see them, so a strange sound is never a mystery.
- Switching from the classic app counts as already using Cascade: Advanced.
- Several accounts: the layout belongs to the computer, not the account.
- The phone layout: the same pages, one per screen.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: A clickable prototype of both layouts MUST be approved by the maintainer before app work starts.
- **FR-002**: Both layouts MUST read and write the same stored settings. No setting may exist only in Simple.
- **FR-003**: Advanced MUST stay as Settings is today.
- **FR-004**: Simple MUST have at most seven pages and at most six settings on a page.
- **FR-005**: Simple MUST name things by what they do for the person, without bitrates, codecs or source names.
- **FR-006**: Changing a setting in Simple MUST do exactly what it does in Advanced, including its warnings and checks.
- **FR-007**: The switch MUST be visible on every Settings page in both layouts, reachable by keyboard and labeled.
- **FR-008**: The choice MUST be remembered and MUST NOT be reset by an update.
- **FR-009**: Every existing link to a setting MUST still reach it in either layout.
- **FR-010**: A new setting added later MUST appear in Advanced; adding it to Simple is a separate decision.

### Key Entities

- **Layout choice**: Simple or Advanced, one per computer.
- **Simple page**: a name, an icon and an ordered list of existing settings, some shown with plainer choices.

## Success Criteria *(mandatory)*

- **SC-001**: People new to the app finish the five tasks in User Story 2 in under 30 seconds each.
- **SC-002**: Switching layouts changes no stored value, checked across every setting.
- **SC-003**: Every setting in Settings today is still reachable, in at most two clicks more than now.

## Assumptions

- The prototype is a standalone page, like the 2.2.0 settings and glass buttons prototypes in `docs/`.
- The Style menu stays the one place for tuning looks. Simple only borrows four of its settings.
- The first-run wizard does not ask which layout to use; it starts in Simple.
- Searching within Settings is out of scope. It may be the better answer for Advanced and is worth looking at once the prototype is on the table.
