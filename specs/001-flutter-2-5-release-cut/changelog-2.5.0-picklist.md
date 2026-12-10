# 2.5.0: what shipped, to pick from (T078)

Raw material for CHANGELOG.md's 2.5.0 section, taken from the work log in the to-do note and tasks.md. Jon writes the notes; nothing here is published. Delete this file once 2.5.0 is out.

The `### Flutter` section is what the app's What's New shows on the first launch of 2.5.0. It renders `####` headings, `- ` list items (one level of tab-indented sub-items), `**bold**`, `*italic*` and `[links](https://...)`; keep it short enough to read in a dialog, since "Full changelog" links to the rest.

## Flutter

### The app itself
- First release of the Flutter app: Windows, macOS (Apple silicon), Linux tarball and Android. Much lighter than the classic app (about 4% CPU while playing against about 28 to 30% on the same VMs).
- On a Mac the Flutter app is now "Cascade" (`xyz.chaosinc.cascade`), with its own in-place updater; the native Swift Mac app is gone.
- Switching from the classic app brings the account, settings, lyric look, translation switches, SpicyLyrics key and tips along, with no setup wizard again. Switch back is in Settings, About until 3.0.
- What's New on the first launch of each version (this dialog).

### Sign in
- New sign-in screen: the address is checked as you type ("Found it: server, Jellyfin version"), and Quick Connect's code appears by itself, falling back to the password form when the server has Quick Connect off.
- Servers found: your saved servers, Jellyfin servers on your network (UDP 7359; Docker needs `-p 7359:7359/udp`) and Tailscale or NetBird peers, one click to fill the address.
- Saved accounts with their own downloads and settings.

### Now Playing
- Background of soft color blobs from the cover, and an accent that follows the album.
- Controls under the art is the one non-Focus layout; Lyrics and Queue switch over their panel.
- Fix the match: search SpicyLyrics for the right lyrics (with your key, or through Cascade Server), pin them and nudge the timing.
- Vinyl cover style: sleeves and records through a crossfade, the record turning at the song's tempo (with Cascade Server's tempo, or an MP3's BPM tag in Local mode).

### Lyrics
- Translation of Japanese, Korean and Chinese lyrics, on your device: Apple Translation on the Mac, Cascade's own models everywhere else (and on the Mac if you prefer).
- Your own SpicyLyrics key in Settings, Integrations (pending SpicyLyrics' app approval).
- In Local mode a synced .lrc beside the song wins.

### Style menu and settings
- Presets: copy as text, export and import `.cascadepreset` files, the same format as the classic app.
- Font for the whole app (Default, Helvetica, Georgia, Monospace or your own).
- Server style: an admin can offer or enforce a lyrics look for everyone on the server.
- Settings regrouped (Playback is Sound, Queue, Crossfade, Equalizer; Lyrics source under Lyrics; Benchmark under Help), tips for first-timers, and a switch to quiet the small messages.

### Video
- Series pages with episode stills and resume bars, a tab per season, and a grid view.
- Videos take over the system's media controls (Control Center, the Windows overlay, MPRIS): AirPods out or a media key pauses the film.
- Subtitles default to your system's language rather than whatever track the file flags.
- More player keys: End, frame steps, Shift+N and Shift+P for episodes, chapters, M to mute.

### Everything else
- Local mode: music and films from folders on your computer, no server needed.
- Search shows top matches under the field as you type; Enter opens the full page.
- The Mac's Touch Bar: song card with swipe to skip, and it follows an open video.
- Non-admins see what they cannot do greyed out with the reason, instead of failing.
- Casting from the Jellyfin dashboard is refused in a Waterfall room.
- Keyboard: Space and other keys type in text fields again; Cmd+[ and Cmd+] on the Mac.

## Desktop (the classic app)
- "Try the new Cascade" in Settings, About swaps the Flutter app in place, signed in, with your settings. On a Mac it replaces the native Mac switch, on Apple silicon only.
- Mac updates delete the downloaded DMG and their script afterwards.
- Artist tags written as "A; B" show as A, B, and songs show their own artists rather than the album artist.
- electron-builder 26.
