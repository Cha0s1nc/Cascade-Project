// Unison (unison.betterlyrics.org), Better Lyrics' community lyrics: public,
// no key, word-timed TTML made by hand. Free to use in an open source app that
// credits Unison and the submitter, both linked, wherever the lyrics show.
import { searchTitle } from './kugou.ts'
import { hasRealWordEnds, type LyricLine } from './lyrics.ts'
import type { SpicyCredit } from './spicy-lyrics.ts'
import { parseTtmlLyrics } from './ttml-lyrics.ts'

const UNISON = 'https://unison.betterlyrics.org'

/** The words their attribution rules ask for. */
export const UNISON_PROVIDER = 'Lyrics from Unison'

/** Whether a credit is Unison's rather than SpicyLyrics'. */
export const isUnisonCredit = (c: { provider?: unknown } | null | undefined): boolean => c?.provider === UNISON_PROVIDER

/** The lookup for a song. Their length match (2 s) keeps other versions out. */
export function unisonUrl(title: string, artist: string, album: string, seconds: number): string {
  const q = new URLSearchParams({ song: searchTitle(title), artist })
  if (album) q.set('album', album)
  if (seconds > 0) q.set('duration', String(Math.round(seconds)))
  return `${UNISON}/lyrics?${q}`
}

/** How far past the end of the file a sync may run before it is for another version (seconds). */
const END_TOLERANCE_SEC = 1.5

/**
 * An answer's word-timed lines and credit. Null for anything only line-timed
 * or plain (LRCLIB's and the server's to give), for a sync that runs past the
 * song, for one timed to a linked video (it can be another release), and for
 * an answer with no one to credit.
 *
 * `held`: whether this sheet's word ends can be trusted for held notes. Most
 * submitters stop a word where the singing stops, some run every word up to
 * the next, so it is judged song by song (hasRealWordEnds).
 */
export function parseUnison(json: unknown, seconds: number): { lines: LyricLine[], credit: SpicyCredit, held: boolean } | null {
  const d = (json as { data?: Record<string, unknown> } | null)?.data
  if (!d || d.matchedBy === 'linked_video' || d.format !== 'ttml' || d.syncType !== 'richsync' || typeof d.lyrics !== 'string') return null
  const by = d.submitter as { keyId?: unknown, displayName?: unknown } | null | undefined
  const name = typeof by?.displayName === 'string' ? by.displayName.trim() : ''
  if (!name || typeof d.videoId !== 'string' || !/^[\w-]{11}$/.test(d.videoId)) return null
  const lines = parseTtmlLyrics(d.lyrics)
  if (!lines?.some(l => l.Words?.length)) return null
  const last = Math.max(...lines.map(l => l.Start))
  if (seconds > 0 && last > (seconds + END_TOLERANCE_SEC) * 10_000_000) return null
  const curator = typeof by?.keyId === 'string' && /^[0-9a-f]{16,128}$/i.test(by.keyId) ? `${UNISON}/curator/${by.keyId}` : null
  return {
    lines,
    held: hasRealWordEnds(lines),
    credit: { provider: UNISON_PROVIDER, url: `${UNISON}/song/${d.videoId}`, uploader: { name, url: curator }, maker: null },
  }
}
