// LRCLIB's `lyricsfile` (Lyricsfile 1.0, a small YAML document), read for the
// word times its `syncedLyrics` leaves out. Only the shape LRCLIB writes is
// read, not YAML at large; anything else gives null, and the caller falls back
// to `syncedLyrics`.
//
//   version: '1.0'
//   lines:
//   - text: Hello there
//     start_ms: 6320
//     end_ms: 9500
//     words:
//     - text: 'Hello '
//       start_ms: 6320
import type { LyricLine, LyricWord } from './lyrics.ts'

const TICKS_PER_MS = 10_000

type Entry = Record<string, string>
const ms = (v: string | undefined): number | null => v != null && /^\d+(\.\d+)?$/.test(v) ? Number(v) : null

/** A one-line YAML scalar, or null for one this does not read. */
function scalar(raw: string): string | null {
  const v = raw.trim()
  if (v[0] === "'") return /^'(?:[^']|'')*'$/.test(v) ? v.slice(1, -1).replace(/''/g, "'") : null
  if (v[0] === '"') {
    try { return String(JSON.parse(v)) } catch { return null }
  }
  return /^[|>&*!%@`[{]/.test(v) ? null : v
}

/** The document's entries, each line with its words. Null when unreadable. */
function read(yaml: string): { version: string, lines: { entry: Entry, words: Entry[] }[] } | null {
  let version = '', section = '', dash = -1
  const lines: { entry: Entry, words: Entry[] }[] = []
  let at: Entry | null = null
  for (const raw of yaml.split(/\r?\n/)) {
    if (!raw.trim() || raw.trimStart()[0] === '#') continue
    const indent = raw.length - raw.trimStart().length
    let content = raw.trimStart()
    if (indent === 0 && content[0] !== '-') {
      const m = /^([\w-]+):(.*)$/.exec(content)
      section = m ? m[1] : ''
      if (section === 'version') version = scalar(m![2]) ?? ''
      continue
    }
    if (section !== 'lines') continue
    if (content.startsWith('- ')) {
      if (dash < 0) dash = indent
      at = {}
      if (indent === dash) lines.push({ entry: at, words: [] })
      else if (lines.length) lines[lines.length - 1].words.push(at)
      content = content.slice(2).trimStart()
    }
    const m = /^([\w-]+):(?:\s(.*))?$/.exec(content)
    if (!m || !at) return null
    // Back out of the words, a line's own later keys belong to the line.
    if (lines.length && indent <= dash + 2 && !raw.trimStart().startsWith('- ')) at = lines[lines.length - 1].entry
    const value = scalar(m[2] ?? '')
    if (value == null) {
      if (m[1] === 'text') return null
      continue
    }
    at[m[1]] = value
  }
  return { version, lines }
}

/** How far a line's words may sit from its own line time before they are
 *  taken as misplaced (2 s). */
const MAX_DRIFT_MS = 2000

/**
 * The word-timed lines of a Lyricsfile, or null when it has no usable word
 * times. `synced` is the same record's `syncedLyrics`, parsed.
 *
 * LRCLIB's word times look machine-made (they fall on a 20 ms grid) and go
 * wrong in patches: a whole chorus of ad-libs landing on one instant. A line
 * like that loses its words and keeps its line time, from `synced` where the
 * two sheets have the same lines. With less than half the lines left, the
 * sheet is not word-timed at all.
 *
 * A word's End is its own when the file gives one, else the next word's start.
 */
export function parseLyricsfile(yaml: string, synced: LyricLine[] = []): LyricLine[] | null {
  const doc = read(yaml)
  if (!doc || doc.version !== '1.0') return null
  const entries = doc.lines.filter(l => ms(l.entry.start_ms) != null && (l.entry.text ?? '').trim())
  const paired = synced.length === entries.length && entries.every((l, i) => l.entry.text.trim() === synced[i].Text.trim())
  let timed = 0
  const out = entries.map(({ entry, words: raw }, i): LyricLine => {
    const start = ms(entry.start_ms)!, end = ms(entry.end_ms), text = entry.text.trim()
    const next = entries[i + 1] ? ms(entries[i + 1].entry.start_ms)! : null
    const lineStart = paired ? synced[i].Start : start * TICKS_PER_MS
    const plain: LyricLine = { Start: lineStart, End: paired ? synced[i].End : null, Text: text, Words: null }
    const words = raw.map(w => ({ start: ms(w.start_ms), end: ms(w.end_ms), text: w.text ?? '' })).filter(w => w.text.trim())
    const starts = words.map(w => w.start)
    if (!words.length || starts.some((s, k) => s == null || (k > 0 && s < starts[k - 1]!))) return plain
    if (words.length > 2 && new Set(starts).size <= words.length / 2) return plain
    if (Math.abs(starts[0]! * TICKS_PER_MS - lineStart) > MAX_DRIFT_MS * TICKS_PER_MS) return plain
    // Words written without their spaces: put them back where the line has them.
    const spaced = words.map(w => w.text).join('').trim() !== text && words.map(w => w.text.trim()).join(' ') === text
    timed++
    const lyricWords = words.map((w, k): LyricWord => {
      const stop = w.end ?? starts[k + 1] ?? end ?? next
      return {
        Start: w.start! * TICKS_PER_MS,
        End: stop == null ? null : Math.max(stop, w.start!) * TICKS_PER_MS,
        Text: spaced && k < words.length - 1 ? `${w.text.trim()} ` : w.text,
      }
    })
    return { Start: lyricWords[0].Start, End: end == null ? null : end * TICKS_PER_MS, Text: text, Words: lyricWords }
  })
  return timed > 0 && timed * 2 >= out.length ? out.sort((a, b) => a.Start - b.Start) : null
}
