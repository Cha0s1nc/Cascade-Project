# cascade.chaosinc.xyz

The project's site, as one Cloudflare Worker (`cascade-site`):

- `cascade.chaosinc.xyz` serves `public/` (the landing page), the maintainer login at `/login`, and the announcements panel at `/admin/announcements`.
- `cascade.fallwater.dev` is the same site under its next address, added by the next deploy. Sign in at the old one until its callback URL is on the GitHub OAuth App too.
- `announcements.cascade.chaosinc.xyz` serves only the feed, which every Cascade app fetches at launch. It is `announcements.json` in the `cascade-plugins` R2 bucket, so `plugins.chaosinc.xyz/announcements.json` is the same file.

Login is GitHub OAuth. Only the logins in `ALLOWED_LOGINS` (`wrangler.toml`) get in, checked on every request, so removing a name locks that person out at once. Each saved announcement records the GitHub login that last changed it as `author`. The apps ignore that field. Every save is checked by `validateFeed` (`src/announcements.js`, tested in `desktop/test/announcements.test.ts`), so a malformed entry never reaches anyone.

## The landing page

`public/index.html` is one static page with no build step. It shows the screenshots for the visitor's platform (macOS, Windows, Linux or iPhone, Mac when it can't tell), with a switcher under the hero, and fills the download buttons from `releases.json` on chaosinc.xyz (GitHub's latest release if that fails). Until it loads, every button goes to the latest release on GitHub.

- `assets/<mac|windows|linux>/` holds `home.jpg`, `player.jpg` (Now Playing on the lyrics) and `tv.jpg` (a TV show page), stills of the 2.5 Flutter app: Home and Now Playing from the final 2.5.0 (2d468fd), the TV page from 5e8a7f7, where it looked the same apart from the playback timer. Each is an unedited window capture at 1440 by 900 at 2x with the OS's own window buttons in it (the Mac window in front, so its buttons are in color), resized to 1600 wide, so the page draws no buttons over them. The full-size PNGs are on the `site/2.5-captures` branch.
- `assets/ios/` and `assets/video/ios.mp4` came from the iPhone 17 Pro simulator, and still show the earlier iPhone UI. The desktop shots have no video: the old lyrics loops and click-to-full-screen clips showed the Electron UI and were removed with 2.5.
- The desktop shots use demo data on jellyfin12: a non-admin `Listener` account that sees only the `Demo Music`, `Demo Movies` and `Demo Shows` libraries (files under `/srv/appdata/jellyfin12/config/listener-demo/`, with `sources.json` listing each source and license). Music is Creative Commons from archive.org (CC BY: Josh Woodward, Cloudkicker, Kai Engel, Chris Zabriskie; CC0: Komiku, Monplaisir, Loyalty Freak Music); films and the Caminandes series are the Blender Foundation's, CC BY. The CC BY artists are credited in the page footer, so keep that line wherever these shots go. Listener's play history, favorites and resume points were set by hand for the shot.
- `assets/demo/crossfade.mp4` is the app's own cover slice, recorded with `cascadeDebug.artSlice` (6 s fades, 9 s apart, A to B and back, so it loops; recorded on the Linux VM at one-eighth speed through the debugger and sped back up, since the VM cannot draw it at 60 fps live). The graph's dots read the video's clock: if it is ever re-recorded, `FADES` in the page script holds the fade start times.
- The equalizer demo plays nothing until Try it. Its beat is synthesized in the page with Web Audio, so there is no recording to license, and it runs through five peaking filters (Q 1) with the app's presets and its automatic preamp (minus the largest boost).
- Retake them all together after a visible UI change, so the platforms keep matching. Block playback reports in every test copy while you do.
- `assets/icon-*.png` are resized copies of the app icon and fall under `shared/assets/LICENSE`, not the GPL. `assets/fonts/` is Bricolage Grotesque under its own `OFL.txt`, self-hosted so the page loads nothing from Google.

## Setting it up

1. Create a GitHub OAuth App (github.com/settings/developers, OAuth Apps, New):
   - Homepage URL: `https://cascade.chaosinc.xyz`
   - Authorization callback URL: `https://cascade.chaosinc.xyz/login/callback`, wildcard matching off
   - Generate a client secret.
2. From this folder, set the three secrets (each prompts for the value):

       npx wrangler secret put GITHUB_CLIENT_ID
       npx wrangler secret put GITHUB_CLIENT_SECRET
       npx wrangler secret put SESSION_SECRET

   For `SESSION_SECRET`, paste the output of `openssl rand -hex 32`. Changing it signs everyone out.
3. Deploy: `npx wrangler deploy`. The custom domains, their DNS records and certificates are created on the first deploy.

## Running it locally

`npx wrangler dev` runs it at `http://localhost:8787` with a local, empty R2 bucket, never the real one. It reads secrets from `.dev.vars` (gitignored). To sign in locally, add `http://localhost:8787/login/callback` as a second callback URL on the OAuth App.

## Later

- A second maintainer: add their GitHub login to `ALLOWED_LOGINS` and deploy. If the project moves to a GitHub org, switch `allowed()` in `src/index.js` to a team membership check (that needs the `read:org` scope).
- Saves are last-write-wins. Fine for one or two people. Add an R2 etag check (`onlyIf`) if two people ever edit at the same time.
