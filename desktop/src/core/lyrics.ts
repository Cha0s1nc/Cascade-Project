// Lyric parsing. No DOM, no Electron - this is one of the pieces that ports to
// webOS/Tizen/React Native as-is.
//
// All times are in "ticks": 100-nanosecond units, matching Jellyfin's convention.
// 1ms = 10,000 ticks.

export interface LyricWord {
  Start: number
  /** Filled in from the next word's Start; the final word of a line is resolved
   *  from the next line's Start once all lines are parsed. */
  End: number | null
  Text: string
}

export interface LyricLine {
  Start: number
  End: number | null
  Text: string
  /** null for plain LRC lines; populated for karaoke (word-level) formats. */
  Words: LyricWord[] | null
  /** Background vocals sung over this line, drawn smaller underneath it the
   *  way Apple Music and SpicyLyrics do. Only SpicyLyrics' syllable syncs
   *  carry them separately; every other source leaves this out. */
  Background?: LyricWord[] | null
  /** Sung by the second voice in a duet, drawn on the right as Apple Music and
   *  SpicyLyrics do. Only SpicyLyrics marks it (OppositeAligned); every other
   *  source leaves it out, and every line then sits on the usual side. */
  Opposite?: boolean
}

/** The shortest silence between two words of a line that counts as a pause (0.1 s). */
const PAUSE_TICKS = 1_000_000

/**
 * Whether a sheet's word ends say when the singing stops, so a long word is a
 * held note and may swell. In a sheet whose words each run up to the next one,
 * a word before a pause looks just as long and is not held (what Kugou does),
 * so held notes there would swell over silence. The sign of real ends is that
 * some words stop short: at least two pauses inside lines.
 */
export function hasRealWordEnds(lines: LyricLine[]): boolean {
  let pauses = 0
  for (const { Words: w } of lines) {
    for (let i = 0; w && i + 1 < w.length; i++) {
      if (w[i].End != null && w[i + 1].Start - w[i].End! >= PAUSE_TICKS && ++pauses >= 2) return true
    }
  }
  return false
}

const lastEnd = (words: LyricWord[] | null | undefined): number | null =>
  words?.length ? words[words.length - 1].End : null

/**
 * Which line to show as current, given `baseIdx` (the last line whose Start has
 * passed). Shared by the side panel and the overlay, which used to carry this
 * logic twice.
 *
 * Promote early: once a karaoke line is completely sung, move to the next one
 * rather than sitting dim until the next line's own start. "Completely"
 * includes its background vocals: promoting on the lead alone closed the
 * background row the moment those vocals began, so they were never seen.
 *
 * Background vocals that run on into the next line are not handled here: that
 * is an overlap like any other, and activeLyricRange lights both lines as a
 * group. (A hold that kept the earlier line current did this before, and left
 * the next line dark while it was being sung.)
 */
export function currentLyricIndex(lines: LyricLine[], baseIdx: number, nowTicks: number): number {
  const cur = lines[baseIdx]
  if (cur?.Words?.length && lines[baseIdx + 1]) {
    const leadEnd = lastEnd(cur.Words)
    const bgEnd = lastEnd(cur.Background)
    const end = leadEnd == null ? null : Math.max(leadEnd, bgEnd ?? leadEnd)
    if (end != null && nowTicks >= end) return baseIdx + 1
  }
  return baseIdx
}

/** How close a line must follow the one before to count as tight. */
export const TIGHT_GAP_TICKS = 5_000_000   // 0.5s

/**
 * The line after `activeIdx` when it is tight (starts within TIGHT_GAP_TICKS
 * of the active line's end, without overlapping it) and starts within
 * `leadTicks` from now, so the scroll can head there early. Null otherwise,
 * including when the active line's end is unknown (plain LRC).
 */
export function tightScrollTarget(lines: LyricLine[], activeIdx: number, nowTicks: number, leadTicks: number): number | null {
  const cur = lines[activeIdx], next = lines[activeIdx + 1]
  if (!cur || next?.Start == null || !(leadTicks > 0)) return null
  const end = lineEndTicks(cur)
  if (end == null) return null
  const gap = next.Start - end
  if (gap < 0 || gap > TIGHT_GAP_TICKS) return null
  return next.Start - nowTicks <= leadTicks ? activeIdx + 1 : null
}

/** When a line is sung to: the latest of its own End, its last word's and
 *  its last background word's. Null when nothing says (plain LRC). */
export function lineEndTicks(line: LyricLine): number | null {
  const ends = [line.End, lastEnd(line.Words), lastEnd(line.Background)].filter((t): t is number => t != null)
  return ends.length ? Math.max(...ends) : null
}

/**
 * How long an earlier line stays lit with the current one after it is sung
 * (background vocals included), before it dims like any past line.
 */
export const LAYER_LINGER_TICKS = 7_000_000   // 0.7s

/**
 * The lines to show as current, [first, last], around `idx` (currentLyricIndex).
 * When a line starts before the previous one has ended (a duet, a call and
 * response, a background vocal running on), the earlier line stays lit with
 * it instead of dimming mid-word, and goes out of focus LAYER_LINGER_TICKS
 * after it is sung. Each earlier line goes on its own end, not the group's.
 *
 * Only lines that overlap the CURRENT line, not a chain of overlaps: in a verse
 * where each line's background runs into the next ("Notion", The Rare
 * Occasions), chaining lit the whole verse at once, including lines long done.
 * Lines with no end time (plain LRC) never overlap, so this is [idx, idx].
 * The range is contiguous, so a line between two still lit stays lit too.
 */
export function activeLyricRange(lines: LyricLine[], idx: number, nowTicks: number): [number, number] {
  const cur = lines[idx]
  if (!cur) return [idx, idx]
  let first = idx
  for (let i = idx - 1; i >= 0; i--) {
    const end = lineEndTicks(lines[i] as LyricLine)
    if (end == null || cur.Start >= end) break
    if (nowTicks < end + LAYER_LINGER_TICKS) first = i
  }
  return [first, idx]
}

/** A word held at least this long gets the emphasis glow. */
export const EMPHASIS_MIN_TICKS = 10_000_000   // 1s

/**
 * Whether a karaoke word is held long enough to be emphasised (a glow and a
 * slight lift while it is sung), after Apple Music's and SpicyLyrics' look:
 * held notes stand out from the syllables that pass quickly. Short enough
 * words only: a long word stretched over a second is not a held note, it is
 * just a long word.
 */
export function isEmphasisWord(w: LyricWord): boolean {
  if (w.End == null || w.End - w.Start < EMPHASIS_MIN_TICKS) return false
  const letters = w.Text.replace(/[^\p{L}\p{N}]/gu, '')
  return letters.length > 0 && letters.length <= 12
}

const TICKS_PER_MS = 10_000

/** 2s, used when the last line has no following line to borrow an end time from. */
const LAST_WORD_FALLBACK_TICKS = 20_000_000

function lrcTimeToTicks(mm: string, ss: string): number {
  return Math.round((parseInt(mm) * 60 + parseFloat(ss)) * 10_000_000)
}

/**
 * Parse standard LRC, or Enhanced LRC (karaoke word-level), into lyric lines.
 *
 * Standard:  [mm:ss.xx]text
 * Enhanced:  [mm:ss.xx]<mm:ss.xx>word<mm:ss.xx>word...
 */
export function parseLRC(text: string): LyricLine[] {
  const lines: LyricLine[] = []

  for (const raw of text.split('\n')) {
    // Fractional seconds are optional. Requiring them silently dropped every
    // `[mm:ss]` line - a common LRC style - so files written that way lost
    // most of their content with no error. Metadata tags ([ar:], [offset:])
    // still fail the \d+ minutes group and are skipped as before.
    const m = raw.match(/^\[(\d+):(\d+(?:\.\d+)?)\](.*)$/)
    if (!m) continue

    const startTicks = lrcTimeToTicks(m[1], m[2])
    const content = m[3]

    if (content.includes('<')) {
      const words: LyricWord[] = []
      // Same optional-decimal rule as the line timestamps above.
      const wordRe = /<(\d+):(\d+(?:\.\d+)?)>([^<\[]*)/g
      let wm: RegExpExecArray | null

      // Per-character sources (Chinese karaoke formats, .slrc) give every space its
      // own timestamped token. Those read as "symbols" below, and trimStart() would
      // delete them outright - collapsing the whole line into one run-on string.
      // Tracked separately so a bundled trailing space (per-word LRC: "<ts>word ")
      // still gets trimmed before punctuation, which is what trimEnd is there for.
      let pendingSpace = false

      while ((wm = wordRe.exec(content)) !== null) {
        const wText = wm[3]
        if (!wText) continue
        if (!wText.trim()) { pendingSpace = words.length > 0; continue }

        // Symbols/punctuation with no letters or digits - attach to previous word
        const isSymbol = !/[\p{L}\p{N}]/u.test(wText)
        if (isSymbol && words.length > 0 && !pendingSpace) {
          const prev = words[words.length - 1]
          prev.Text = prev.Text.trimEnd() + wText.trimStart()
        } else {
          if (pendingSpace) words[words.length - 1].Text += ' '
          words.push({ Start: lrcTimeToTicks(wm[1], wm[2]), End: null, Text: wText })
        }
        pendingSpace = false
      }

      for (let i = 0; i < words.length - 1; i++) words[i].End = words[i + 1].Start

      // Last word's End is filled in below - it needs the next line's start.
      const fullText = words.map(w => w.Text).join('').trim()
      if (fullText) {
        lines.push({ Start: startTicks, End: null, Text: fullText, Words: words.length ? words : null })
      }
    } else {
      const t2 = content.trim()
      if (t2) lines.push({ Start: startTicks, End: null, Text: t2, Words: null })
    }
  }

  // Fill in the end time for each line's last word using the next line's start.
  for (let i = 0; i < lines.length; i++) {
    const ws = lines[i].Words
    if (!ws?.length) continue
    const last = ws[ws.length - 1]
    if (last.End == null) {
      last.End = lines[i + 1]?.Start ?? (last.Start + LAST_WORD_FALLBACK_TICKS)
    }
  }

  return lines
}

/**
 * Parse decrypted Kugou KRC into lyric lines.
 *
 * Line:  [{line_start_ms},{line_duration_ms}]<word_offset_ms,word_duration_ms,0>text...
 * Word offsets are relative to the line start.
 */
export function parseKrc(krcText: string): LyricLine[] {
  const lines: LyricLine[] = []

  for (const rawLine of krcText.split('\n')) {
    const line = rawLine.trim()
    const lineMatch = line.match(/^\[(\d+),(\d+)\](.*)$/)
    if (!lineMatch) continue                       // skip [ti:], [ar:], [offset:] tags

    const lineStartMs = parseInt(lineMatch[1])
    const lineEndMs = lineStartMs + parseInt(lineMatch[2])
    const content = lineMatch[3]

    const wordRegex = /<(\d+),(\d+),\d+>([^<]*)/g
    const words: LyricWord[] = []
    let fullText = ''
    let wm: RegExpExecArray | null

    while ((wm = wordRegex.exec(content)) !== null) {
      const wOffMs = parseInt(wm[1])
      const wDurMs = parseInt(wm[2])
      const wText = wm[3]
      if (!wText) continue
      fullText += wText
      words.push({
        Start: (lineStartMs + wOffMs) * TICKS_PER_MS,
        End: (lineStartMs + wOffMs + wDurMs) * TICKS_PER_MS,
        Text: wText,
      })
    }

    fullText = fullText.trim()
    if (!fullText) continue
    lines.push({
      Start: lineStartMs * TICKS_PER_MS,
      End: lineEndMs * TICKS_PER_MS,
      Text: fullText,
      Words: words.length > 0 ? words : null,
    })
  }

  return lines
}

/**
 * Compare two lyric results by word overlap, to catch a source returning a
 * completely different song. Returns true when they plausibly match.
 */
export function lyricsTextMatch(
  a: { lines: LyricLine[] } | null | undefined,
  b: { lines: LyricLine[] } | null | undefined,
): boolean {
  if (!a || !b) return true

  const words = (r: { lines: LyricLine[] }) => new Set(
    r.lines.map(l => l.Text).join(' ').toLowerCase().match(/[a-z]{3,}/g) || []
  )

  const aw = words(a)
  const bw = words(b)

  // Skip the check when either side has too few Latin words (e.g. Japanese songs).
  if (aw.size < 5 || bw.size < 5) return true

  const inter = [...aw].filter(w => bw.has(w)).length

  // At least 60% of the smaller set must appear in the larger. Common words alone
  // take a third of all pairs of different English songs past 25%; the same song
  // from two sources shares 90% or more, censoring and typos included.
  return inter / Math.min(aw.size, bw.size) >= 0.6
}

/** Whether a track's own tags say it is instrumental: "Instrumental" in the
 *  title, album or a genre, an "Off Vocal" version, or an "(Inst.)" tag.
 *  Only used once every lyrics source has come back empty, to say "this is
 *  instrumental" instead of "no lyrics found"; it never hides lyrics a source
 *  did return, since a title can say instrumental and still be sung over. */
export function looksInstrumental(item: { Name?: string; Album?: string; Genres?: string[] } | null | undefined): boolean {
  if (!item) return false
  const tagged = /\binstrumentals?\b|\boff[\s-]?vocal\b|[([]\s*inst\.?\s*[)\]]/i
  return [item.Name, item.Album, ...(item.Genres ?? [])].some(s => !!s && tagged.test(s))
}
