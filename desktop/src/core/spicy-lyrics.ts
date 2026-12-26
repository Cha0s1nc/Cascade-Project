// SpicyLyrics API response -> Cascade's lyric lines, plus the credit the API's
// terms require wherever those lyrics are shown.
//
// Shape checked against the reference's embedded OpenAPI schema
// (developers.spicylyrics.org/docs/reference/get.lyrics, 2026-09-23):
//   Body.Type 'Syllable' -> Content[] of { Lead: {Syllables[]}, Background?: [...] }
//   Body.Type 'Line'     -> Content[] of { Text, StartTime, EndTime }
//   Body.Type 'Static'   -> Lines[] of { Text }            (Lines, not Content)
// Every time is SECONDS as a float; Cascade keeps ticks (1s = 10,000,000).
//
// OppositeAligned marks a duet's second voice; it becomes LyricLine.Opposite.
// Deliberately not used: TranslatedText and TransliteratedText (Cascade has
// its own on-device translation; mixing two would disagree line by line).

/** The duet flag, only when set, so ordinary lines keep their old shape. */
const opposite = (c: Record<string, unknown>) => c.OppositeAligned === true ? { Opposite: true } : {}

import type { LyricLine, LyricWord } from './lyrics.ts'

const TICKS_PER_SEC = 10_000_000

export type SpicySource = 'spicy_lyrics' | 'apple_music' | 'spotify' | 'unknown'

export interface SpicyContributor { name: string, url: string | null }

/** What the lyrics UI must show next to SpicyLyrics lyrics, and Unison's
 *  (unison.ts). `provider` is always shown; uploader and maker only exist for
 *  a community sync. `url` links the provider, which only Unison asks for. */
export interface SpicyCredit {
  provider: string
  url?: string | null
  uploader: SpicyContributor | null
  maker: SpicyContributor | null
}

export interface SpicyConversion {
  lines: LyricLine[]
  credit: SpicyCredit
}

const PROVIDER_LABEL: Record<SpicySource, string> = {
  spicy_lyrics: 'Spicy Lyrics',
  apple_music: 'Apple Music via Spicy Lyrics',
  spotify: 'Spotify via Spicy Lyrics',
  unknown: 'Spicy Lyrics',
}

type Obj = Record<string, unknown>
const isObj = (v: unknown): v is Obj => !!v && typeof v === 'object' && !Array.isArray(v)
const arr = (v: unknown): unknown[] => Array.isArray(v) ? v : []
const str = (v: unknown): string => typeof v === 'string' ? v : ''

/** Seconds to ticks, or null for anything that is not a usable time. */
function ticks(sec: unknown): number | null {
  return typeof sec === 'number' && Number.isFinite(sec) && sec >= 0 ? Math.round(sec * TICKS_PER_SEC) : null
}

/** Only an https link is ever handed to the OS: this came from a third party. */
export function safeCreditUrl(url: unknown): string | null {
  if (typeof url !== 'string') return null
  try {
    const u = new URL(url)
    return u.protocol === 'https:' ? u.href : null
  } catch {
    return null
  }
}

function contributor(v: unknown): SpicyContributor | null {
  if (!isObj(v)) return null
  const name = str(v.username).trim()
  return name ? { name, url: safeCreditUrl(v.url) } : null
}

/** The credit for a response body. Uploader and maker are read only for a
 *  community sync, as the terms say; for a commercial source they are absent. */
export function spicyCredit(body: unknown): SpicyCredit {
  const b = isObj(body) ? body : {}
  const source = (Object.hasOwn(PROVIDER_LABEL, str(b.source)) ? b.source : 'unknown') as SpicySource
  const attr = source === 'spicy_lyrics' && isObj(b.UploadAttribution) ? b.UploadAttribution : null
  return {
    provider: PROVIDER_LABEL[source],
    uploader: attr ? contributor(attr.Uploader) : null,
    maker: attr ? contributor(attr.Maker) : null,
  }
}

/** One vocal group's syllables as words. `IsPartOfWord` joins a syllable to
 *  the next with no space; otherwise a word carries its trailing space, the
 *  same convention parseLRC uses. Each syllable keeps its own end time, so
 *  gaps between words survive (Enhanced LRC could not carry them). */
function groupWords(group: unknown): LyricWord[] {
  const out: LyricWord[] = []
  const syls = isObj(group) ? arr(group.Syllables) : []
  let prevEnd: number | null = isObj(group) ? ticks(group.StartTime) : null
  syls.forEach((s, i) => {
    if (!isObj(s)) return
    const text = str(s.Text)
    if (!text) return
    const start = ticks(s.StartTime) ?? prevEnd
    if (start == null) return   // no time at all: cannot place it on the clock
    const end = ticks(s.EndTime)
    const last = i === syls.length - 1
    out.push({ Start: start, End: end, Text: text + (s.IsPartOfWord === true || last ? '' : ' ') })
    prevEnd = end ?? start
  })
  return out
}

function syllableLines(content: unknown[]): LyricLine[] {
  const lines: LyricLine[] = []
  for (const c of content) {
    if (!isObj(c)) continue
    const words = groupWords(c.Lead)
    // Background vocals get a row of their own under the lead, as Apple Music
    // and SpicyLyrics draw them; merged into the lead line, two fills ran
    // across one line at once. Several background phrases on one line join
    // into one row, each keeping its own timings.
    const background: LyricWord[] = []
    for (const bg of arr(c.Background)) {
      const bw = groupWords(bg)
      if (!bw.length) continue
      if (background.length) background[background.length - 1].Text = background[background.length - 1].Text.trimEnd() + ' '
      background.push(...bw)
    }
    if (!words.length) continue
    const lead = isObj(c.Lead) ? c.Lead : {}
    const start = ticks(lead.StartTime) ?? words[0].Start
    const end = ticks(lead.EndTime) ?? words[words.length - 1].End
    const text = words.map(w => w.Text).join('').trim()
    if (text) lines.push({ Start: start, End: end, Text: text, Words: words, ...(background.length ? { Background: background } : {}), ...opposite(c) })
  }
  return lines
}

function lineLines(content: unknown[]): LyricLine[] {
  const lines: LyricLine[] = []
  for (const c of content) {
    if (!isObj(c)) continue
    const text = str(c.Text).trim()
    const start = ticks(c.StartTime)
    if (text && start != null) lines.push({ Start: start, End: ticks(c.EndTime), Text: text, Words: null, ...opposite(c) })
  }
  return lines
}

/** Untimed lines use `Start: null`, the same shape LRCLIB's plain lyrics use. */
function staticLines(list: unknown[]): LyricLine[] {
  return list
    .map(l => isObj(l) ? str(l.Text).trim() : '')
    .filter(Boolean)
    .map(t => ({ Start: null as unknown as number, End: null, Text: t, Words: null }))
}

/** How far past the end of the file a sync may run before it is taken to be
 *  for a different version. A little slack for rounding and trailing silence. */
export const SPICY_END_TOLERANCE_SEC = 1.5

/**
 * Whether a SpicyLyrics sync can belong to the file being played. A sync is
 * keyed to a Spotify track, and a song has one per release; the id found for
 * it can belong to another version (a longer edit, a remaster), whose timings
 * drift against this file. Vocals cannot end after the track does, so a sync
 * whose EndTime runs past the file's length is for a different version.
 * Tested on the real case: a 190.7s sync against a 186.6s file ran 3.5s late
 * at the first verse and 8s late by the end.
 *
 * Only catches a LONGER version: a shorter one ends in time and passes. With
 * no EndTime or no known duration there is nothing to judge, so it passes.
 */
export function spicyFitsTrack(raw: unknown, durationSec: number): boolean {
  const body = isObj(raw) && isObj(raw.Body) ? raw.Body : raw
  const end = isObj(body) ? body.EndTime : undefined
  if (typeof end !== 'number' || !Number.isFinite(end) || !(durationSec > 0)) return true
  return end <= durationSec + SPICY_END_TOLERANCE_SEC
}

/**
 * Converts a SpicyLyrics response (the whole envelope, or just its Body) into
 * lines plus the credit to show. Null when there is nothing usable, so the
 * caller falls through to its other sources.
 */
export function convertSpicyLyrics(raw: unknown): SpicyConversion | null {
  const body = isObj(raw) && isObj(raw.Body) ? raw.Body : raw
  if (!isObj(body)) return null
  let lines: LyricLine[]
  if (body.Type === 'Syllable') lines = syllableLines(arr(body.Content))
  else if (body.Type === 'Line') lines = lineLines(arr(body.Content))
  else if (body.Type === 'Static') lines = staticLines(arr(body.Lines))
  else return null
  return lines.length ? { lines, credit: spicyCredit(body) } : null
}

/**
 * The Spotify track id in whatever a user pastes: a share link
 * (open.spotify.com/track/ID?si=..., with or without an /intl-xx/ segment),
 * a spotify:track:ID URI, or the bare 22-character id. Null for anything
 * else, including album, playlist and artist links.
 */
export function parseSpotifyTrackId(input: unknown): string | null {
  if (typeof input !== 'string') return null
  const s = input.trim()
  const id = /^[A-Za-z0-9]{22}$/.test(s) ? s
    : s.match(/^spotify:track:([A-Za-z0-9]{22})$/)?.[1]
    ?? s.match(/^(?:https?:\/\/)?open\.spotify\.com\/(?:intl-[a-z-]+\/)?(?:embed\/)?track\/([A-Za-z0-9]{22})(?:[/?#].*)?$/i)?.[1]
  return id ?? null
}

// ── Asking SpicyLyrics from the app itself ───────────────────────────────────
//
// Without the Cascade Server plugin (Local mode always, a Jellyfin server
// without it otherwise), the main process asks SpicyLyrics directly with the
// person's own key (docs/local-mode-plan.md, section 6). Cascade bundles no
// key: each person makes an app in the SpicyLyrics dashboard and pastes its
// key. A secret key is what SpicyLyrics' own catalog templates issue to native
// players like this one (Rakki, 2026-10-25). A public key does not work: the
// API refuses one with no website origin configured, and the request goes out
// from main, which sends no Origin header (spicy-set-key turns them away).
// The flow is the plugin's (LyricsFetcher.TrySpicyAsync): ListenBrainz Labs
// for up to three Spotify ids, each tried until one fits the file.

/** A SpicyLyrics key as the dashboard hands it out: secret or public. */
export const isSpicyKey = (v: unknown): v is string =>
  typeof v === 'string' && /^sl_(sk|pk)_[A-Za-z0-9_-]{8,256}$/.test(v.trim())

/** A Spotify track id: 22 base62 characters. */
export const isSpotifyTrackId = (v: unknown): v is string => typeof v === 'string' && /^[A-Za-z0-9]{22}$/.test(v)

/**
 * Any id SpicyLyrics' /v1/lyrics/{id} takes, normalized, or null: a Spotify
 * track id (22 base62), an ISRC (two letters, three alphanumerics, seven
 * digits), or an Apple Music track id (digits, up to 20). The three shapes
 * cannot collide, so no kind has to be declared.
 *
 * Here only to read a hand link back: Cascade Server accepts all three now, so
 * a link made in another Cascade client arrives as any of them. ISRC tags
 * usually carry hyphens, so they come out before the check, never after: the
 * id reaches the server's cache as a file name.
 *
 * Not for filtering ListenBrainz output or the saved id lists, which are
 * Spotify ids only; `isSpotifyTrackId` still guards those.
 */
export function normalizeSpicyTrackId(v: unknown): string | null {
  if (typeof v !== 'string') return null
  const s = v.trim()
  if (/^[A-Za-z0-9]{22}$/.test(s)) return s          // Spotify, before Apple: 22 digits is not an Apple id
  if (/^[0-9]{1,20}$/.test(s)) return s              // Apple Music
  const isrc = s.replace(/[\s-]/g, '').toUpperCase()
  return /^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$/.test(isrc) ? isrc : null
}

/** Ids tried per song, most likely first, as the plugin does. */
export const MAX_SPICY_CANDIDATES = 3

/** How long a SpicyLyrics miss stops the same track being asked again. */
export const SPICY_MISS_MS = 24 * 60 * 60 * 1000

/** How long a song ListenBrainz knew no Spotify id for waits before asking again. */
export const SPOTIFY_ID_RETRY_MS = 7 * 24 * 60 * 60 * 1000

/** How long a SpicyLyrics answer is kept: under the terms' 30 days, as the
 *  plugin's cache and Offline Mode's saved lyrics keep it (SPICY_LYRICS_DAYS). */
export const SPICY_CACHE_MS = 25 * 24 * 60 * 60 * 1000

export const spicyCacheFresh = (savedAtMs: unknown, nowMs: number): boolean =>
  typeof savedAtMs === 'number' && Number.isFinite(savedAtMs) && savedAtMs <= nowMs && nowMs - savedAtMs < SPICY_CACHE_MS

export const spicyLyricsUrl = (spotifyId: string): string => `https://api.spicylyrics.org/v1/lyrics/${encodeURIComponent(spotifyId)}`

/** ListenBrainz Labs' keyless metadata lookup, as the plugin asks it: the
 *  album first, then without it (a single or a compilation often files the
 *  recording under another release). */
export function listenBrainzUrl(artist: string, album: string, title: string): string {
  const q = new URLSearchParams({ artist_name: artist, release_name: album, track_name: title })
  return `https://labs.api.listenbrainz.org/spotify-id-from-metadata/json?${q}`
}

/** The Spotify ids in a ListenBrainz answer, first match first, without
 *  repeats; empty when it has none. */
export function spotifyIdsFromListenBrainz(body: unknown): string[] {
  const first = Array.isArray(body) ? body[0] : undefined
  const list = isObj(first) ? arr(first.spotify_track_ids) : []
  return [...new Set(list.filter(isSpotifyTrackId))]
}

/**
 * How long to leave a service alone after it answered `status`: what its
 * Retry-After (seconds or a date) or ListenBrainz's X-RateLimit-Reset-In
 * says, else a minute for a 429 and nothing for anything else. Capped at a
 * day, so a nonsense header cannot switch a source off for good.
 */
export function backoffMs(status: number, headers: { retryAfter?: string | null; resetIn?: string | null }, nowMs: number): number {
  const cap = (ms: number) => Math.max(0, Math.min(ms, 24 * 60 * 60 * 1000))
  const ra = (headers.retryAfter ?? '').trim()
  if (ra) {
    if (/^\d+$/.test(ra)) return cap(Number(ra) * 1000)
    const at = Date.parse(ra)
    if (Number.isFinite(at)) return cap(at - nowMs)
  }
  const reset = Number(headers.resetIn)
  if (status === 429 && headers.resetIn && Number.isFinite(reset)) return cap(reset * 1000)
  return status === 429 ? 60_000 : 0
}
