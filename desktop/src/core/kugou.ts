// Finding a song on Kugou: which searches to try, and which of the answers are
// the song being played. Pure; the requests are main.js's (`kugou-lyrics`).
//
// Its search answers nothing at random for a song it has, and always answers
// something for one it does not, so an empty answer is asked again and an
// answer is checked before it is believed.

export interface KugouCandidate { id?: unknown, accesskey?: unknown, singer?: unknown, song?: unknown, duration?: unknown }

/** A title as other catalogs write it: no "- 2011 Remaster", "(feat. X)" or
 *  "[Deluxe]", but a live, acoustic or remix version stays named as one. */
export function searchTitle(title: string): string {
  const extra = /^(?:feat\b|ft\b|featuring\b|with\b|from\b|bonus\b|deluxe\b|explicit\b|clean\b|album version|single version|original mix|mono\b|stereo\b)|\bremaster(?:ed)?\b/i
  const out = title
    .replace(/\s*[([]([^()[\]]*)[)\]]/g, (all, inside: string) => extra.test(inside.trim()) ? '' : all)
    .replace(/\s+-\s+([^-]+)$/, (all, tail: string) => extra.test(tail.trim()) ? '' : all)
    .replace(/\s+(?:feat\.?|ft\.)\s+.*$/i, '')
    .trim()
  return out || title.trim()
}

/** The searches to try, in order, until one gives lyrics. The first is asked
 *  twice for the empty answers, and the title alone finds songs filed under
 *  another spelling of the artist. */
export function kugouSearches(title: string, artist: string): string[] {
  const short = searchTitle(title)
  const all = artist ? [`${artist} - ${title}`, `${artist} - ${title}`, `${artist} - ${short}`, short] : [title, title, short]
  return all.filter((q, i) => i < 2 || !all.slice(0, i).includes(q))
}

/** The artist to look a song up by: the album's, but the song's own on a
 *  compilation, since no catalog files a song under "Various Artists". */
export function lookupArtist(albumArtist: string | null | undefined, artist: string | null | undefined): string {
  const album = (albumArtist ?? '').trim()
  return album && !(artist && /^(?:various(?: artists?)?|va|v\.a\.)$/i.test(album)) ? album : artist ?? ''
}

const plain = (v: unknown) => (typeof v === 'string' ? v : '').normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim()
const latin = (s: string) => /^[a-z0-9 ]+$/.test(s)

/** Whether two names are the same thing: true when one holds the other, false
 *  when they differ, null when they cannot be compared (another script, or
 *  simplified against traditional Chinese). */
function sameName(a: string, b: string): boolean | null {
  if (!a || !b) return null
  if (` ${a} `.includes(` ${b} `) || ` ${b} `.includes(` ${a} `) || a.replace(/ /g, '') === b.replace(/ /g, '')) return true
  return latin(a) && latin(b) ? false : null
}

/** How far a candidate's length may be from the song's (5 s). */
const MAX_LENGTH_DIFF_MS = 5000

/** How many candidates are downloaded per song, at most. */
export const KUGOU_TRIES = 3

/** The candidates that can be this song, nearest length first (in Kugou's own
 *  order where equal): the length fits, and of title and artist at least one
 *  matches and neither is somebody else's. */
export function kugouMatches(candidates: unknown, title: string, artist: string, durationMs: number): { id: string, accesskey: string }[] {
  if (!Array.isArray(candidates)) return []
  const wantTitle = plain(searchTitle(title)), wantArtist = plain(artist)
  return (candidates as KugouCandidate[])
    .filter(c => c && c.id != null && typeof c.accesskey === 'string' && c.accesskey)
    .map(c => ({ c, off: durationMs > 0 && typeof c.duration === 'number' && c.duration > 0 ? Math.abs(c.duration - durationMs) : 0 }))
    .filter(({ c, off }) => {
      const same = [sameName(wantTitle, plain(searchTitle(String(c.song ?? '')))), sameName(wantArtist, plain(c.singer))]
      return off <= MAX_LENGTH_DIFF_MS && !same.includes(false) && same.includes(true)
    })
    // To the second: finer than that says nothing about which sync is better.
    .sort((a, b) => Math.round(a.off / 1000) - Math.round(b.off / 1000))
    .map(({ c }) => ({ id: String(c.id), accesskey: c.accesskey as string }))
}
