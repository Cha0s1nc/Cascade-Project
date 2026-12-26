// Unison, LRCLIB's word timing and the Kugou search, against the answers in
// shared/fixtures/lyric-sources.json (flutter/test/core/lyric_sources_test.dart
// reads the same file). The words in it are made up.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { hasRealWordEnds, parseKrc, parseLRC, type LyricLine, type LyricWord } from '../src/core/lyrics.ts'
import { parseTtmlLyrics, ttmlTicks } from '../src/core/ttml-lyrics.ts'
import { parseLyricsfile } from '../src/core/lyricsfile.ts'
import { kugouMatches, kugouSearches, lookupArtist, searchTitle } from '../src/core/kugou.ts'
import { isUnisonCredit, parseUnison, unisonUrl } from '../src/core/unison.ts'

const fx = JSON.parse(readFileSync(new URL('../../shared/fixtures/lyric-sources.json', import.meta.url), 'utf8'))

const words = (w: LyricWord[] | null | undefined) => w ? w.map(x => [x.Start, x.End, x.Text]) : null
const shape = (lines: LyricLine[] | null) => lines && lines.map(l => ({
  start: l.Start, end: l.End, text: l.Text, words: words(l.Words), background: words(l.Background), opposite: !!l.Opposite,
}))

for (const c of fx.ttml) test(`TTML: ${c.name}`, () => {
  const lines = parseTtmlLyrics(c.input)
  assert.deepEqual(shape(lines), c.lines)
  if (lines) assert.equal(hasRealWordEnds(lines), c.held)
})

test('TTML times', () => {
  assert.equal(ttmlTicks('1:02.5'), 625_000_000)
  assert.equal(ttmlTicks('01:00:01'), 36_010_000_000)
  assert.equal(ttmlTicks('250ms'), 2_500_000)
  for (const bad of ['', undefined, 'abc', '-1', '1:2:3:4', '10f']) assert.equal(ttmlTicks(bad), null)
})

for (const c of fx.lyricsfile) test(`Lyricsfile: ${c.name}`, () => {
  const lines = parseLyricsfile(c.input, parseLRC(c.synced))
  assert.deepEqual(shape(lines), c.lines)
  if (lines) assert.equal(hasRealWordEnds(lines), c.held)
})

test('real word ends: Kugou and Enhanced LRC run words up to the next one', () => {
  assert.equal(hasRealWordEnds(parseKrc('[0,5000]<0,3000,0>Paper <3000,2000,0>moon\n[5000,4000]<0,3000,0>glow <3000,1000,0>on')), false)
  assert.equal(hasRealWordEnds(parseLRC('[00:01.00]<00:01.00>Paper <00:04.00>moon\n[00:06.00]<00:06.00>glow <00:09.00>on')), false)
})

test('search titles', () => {
  for (const [title, want] of fx.searchTitle) assert.equal(searchTitle(title), want)
})

test('a compilation is looked up by the song\'s own artist', () => {
  assert.equal(lookupArtist('Various Artists', 'The Example'), 'The Example')
  assert.equal(lookupArtist('The Example', 'The Example, Someone'), 'The Example')
  assert.equal(lookupArtist('', 'The Example'), 'The Example')
  assert.equal(lookupArtist('Various Artists', ''), 'Various Artists')
  assert.equal(lookupArtist(undefined, undefined), '')
})

test('Kugou searches and matches', () => {
  for (const c of fx.kugouSearches) assert.deepEqual(kugouSearches(c.title, c.artist), c.searches)
  for (const c of fx.kugouMatches) assert.deepEqual(kugouMatches(c.candidates, c.title, c.artist, c.durationMs).map(m => m.id), c.ids, c.why)
  assert.deepEqual(kugouMatches(null, 'a', 'b', 1), [])
})

test('Unison: the lines, whether notes may be held, and the credit it asks for', () => {
  const { response, seconds, credit } = fx.unison
  const got = parseUnison(response, seconds)
  assert.deepEqual(got?.credit, credit)
  assert.ok(isUnisonCredit(got?.credit))
  assert.ok(!isUnisonCredit({ provider: 'Spicy Lyrics' }))
  assert.equal(got?.held, true)
  assert.equal(got?.lines.length, 3)
  assert.equal(parseUnison(response, 6), null, 'runs past this song: another version')
  const but = (data: object) => parseUnison({ data: { ...response.data, ...data } }, seconds)
  assert.equal(but({ syncType: 'linesync' }), null)
  assert.equal(but({ format: 'lrc' }), null)
  assert.equal(but({ submitter: null }), null, 'no one to credit')
  assert.equal(but({ videoId: '../evil' }), null)
  assert.equal(but({ matchedBy: 'linked_video' }), null, 'timed to a video, maybe of another release')
  assert.equal(but({ submitter: { keyId: '../x', displayName: 'a' } })?.credit.uploader?.url, null)
  assert.equal(parseUnison({ success: false }, seconds), null)
})

test('Unison: the lookup', () => {
  const u = new URL(unisonUrl('Paper Moon - 2011 Remaster', 'Salt & Smoke', 'Glow', 200.4))
  assert.equal(u.origin + u.pathname, 'https://unison.betterlyrics.org/lyrics')
  assert.deepEqual(Object.fromEntries(u.searchParams), { song: 'Paper Moon', artist: 'Salt & Smoke', album: 'Glow', duration: '200' })
})
