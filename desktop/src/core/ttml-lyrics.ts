// TTML lyrics to Cascade's lyric lines: what Unison answers for a word-timed
// song. The same rules as the plugin's LyricFormat/TtmlLyrics.cs, by hand
// rather than with DOMParser: src/core has no DOM (see lyrics.ts).
//
//   <p begin end ttm:agent="v1">        one line
//     <span begin end>word</span>       one word or syllable
//     <span ttm:role="x-bg">...</span>  background vocals, spans inside
//
// Whitespace between two spans ends a word; spans that touch are syllables of
// one word, which stay separate LyricWords with no trailing space.
import type { LyricLine, LyricWord } from './lyrics.ts'

const TICKS_PER_SEC = 10_000_000

const ENTITIES: Record<string, string> = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" }

function decode(s: string): string {
  return s.replace(/&(#x[0-9a-f]+|#\d+|\w+);/gi, (all, name: string) => {
    if (name[0] !== '#') return ENTITIES[name] ?? all
    const code = name[1] === 'x' || name[1] === 'X' ? parseInt(name.slice(2), 16) : parseInt(name.slice(1), 10)
    return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : ''
  })
}

/** A TTML time in ticks: hh:mm:ss.fff, mm:ss.fff, ss.fff, 1.5s or 1500ms. */
export function ttmlTicks(value: string | undefined): number | null {
  const v = (value ?? '').trim()
  const unit = /^(\d+(?:\.\d+)?)(ms|s)$/.exec(v)
  if (unit) return Math.round(Number(unit[1]) * (unit[2] === 'ms' ? TICKS_PER_SEC / 1000 : TICKS_PER_SEC))
  if (!/^\d+(?::\d+){0,2}(?:\.\d+)?$/.test(v)) return null
  return Math.round(v.split(':').reduce((sum, part) => sum * 60 + Number(part), 0) * TICKS_PER_SEC)
}

function attributes(tag: string): Record<string, string> {
  const out: Record<string, string> = {}
  for (const m of tag.matchAll(/([\w:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)) out[m[1]] = decode(m[2] ?? m[3])
  return out
}

interface Syllable { start: number, end: number, text: string, ends: boolean }

/** A span while it is open: its own text, and whether it only holds others. */
interface Span { attrs: Record<string, string>, text: string, holds: boolean, background: boolean, skip: boolean }

const endWord = (list: Syllable[]) => { if (list.length) list[list.length - 1].ends = true }

function toWords(list: Syllable[]): LyricWord[] {
  return list.map((s, i) => ({ Start: s.start, End: s.end, Text: s.text + (s.ends && i < list.length - 1 ? ' ' : '') }))
}

/** The lines of a TTML document, or null when it holds none that are timed. */
export function parseTtmlLyrics(ttml: string): LyricLine[] | null {
  const lines: LyricLine[] = []
  let p: { attrs: Record<string, string>, text: string, lead: Syllable[], background: Syllable[] } | null = null
  let spans: Span[] = []

  const close = (span: Span) => {
    if (!p) return
    const list = span.background ? p.background : p.lead
    if (span.skip) return
    if (span.holds) { endWord(list); return }
    const start = ttmlTicks(span.attrs.begin)
    const text = span.text.trim()
    if (start == null || !text) { if (span.text) endWord(list); return }
    if (/^\s/.test(span.text)) endWord(list)
    list.push({ start, end: Math.max(start, ttmlTicks(span.attrs.end) ?? start), text, ends: /\s$/.test(span.text) })
  }

  const finish = () => {
    if (!p) return
    const opposite = p.attrs['ttm:agent'] != null && !['v1', 'v1000'].includes(p.attrs['ttm:agent']) ? { Opposite: true } : {}
    const words = toWords(p.lead.length ? p.lead : p.background)
    if (words.length) {
      const background = p.lead.length && p.background.length ? { Background: toWords(p.background) } : {}
      lines.push({ Start: words[0].Start, End: words[words.length - 1].End, Text: words.map(w => w.Text).join(''), Words: words, ...background, ...opposite })
    } else {
      // Line timing: the text sits in the line itself, with no timed words.
      const start = ttmlTicks(p.attrs.begin)
      const text = p.text.replace(/\s+/g, ' ').trim()
      if (start != null && text) lines.push({ Start: start, End: ttmlTicks(p.attrs.end), Text: text, Words: null, ...opposite })
    }
    p = null
    spans = []
  }

  for (const [token] of ttml.matchAll(/<!--[\s\S]*?-->|<[^>]*>|[^<]+/g)) {
    if (token[0] !== '<') {
      if (!p) continue
      const top = spans[spans.length - 1]
      const text = decode(token)
      if (!top) p.text += text
      else if (!top.holds) top.text += text
      if ((!top || top.holds) && /\s/.test(text)) endWord(top?.background ? p.background : p.lead)
      continue
    }
    const tag = /^<(\/?)(?:[\w.-]+:)?([\w.-]+)/.exec(token)
    if (!tag) continue
    const [, slash, name] = tag
    if (name === 'p') {
      finish()
      if (!slash && !token.endsWith('/>')) p = { attrs: attributes(token), text: '', lead: [], background: [] }
    } else if (name === 'span' && p) {
      if (slash) {
        const span = spans.pop()
        if (span) close(span)
        continue
      }
      if (token.endsWith('/>')) continue
      const parent = spans[spans.length - 1]
      if (parent) {
        parent.holds = true
        if (/\s/.test(parent.text)) endWord(parent.background ? p.background : p.lead)
      }
      const attrs = attributes(token)
      const role = attrs['ttm:role']
      // Any other role is a translation or romanization riding along: not sung.
      spans.push({ attrs, text: '', holds: false, background: role === 'x-bg' || !!parent?.background, skip: (role != null && role !== 'x-bg') || !!parent?.skip })
    }
  }
  finish()
  return lines.length ? lines.sort((a, b) => a.Start - b.Start) : null
}
