// Diagnostics never keep a sign-in token, key or password. Every token here is made up.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { redactSecrets } from '../src/core/redact.ts'

const fake = 'f4k3t0k3n0000000000000000000000'

test('the diagnostics stream url loses its ApiKey and keeps the rest', () => {
  const out = redactSecrets(`url: https://music.example.test/Audio/abc/universal?UserId=u1&ApiKey=${fake}&Container=mp3`)
  assert.ok(!out.includes(fake))
  assert.ok(out.includes('UserId=u1&ApiKey=<redacted>&Container=mp3'))
})

test('every way a token rides along', () => {
  for (const s of [
    `wss://h/socket?ApiKey=${fake}&deviceId=d`,
    `http://h/x?api_key=${fake}`,
    `http://h/x?a=1&access_token=${fake}#t`,
    `X-Emby-Token: ${fake}`,
    `"X-MediaBrowser-Token": "${fake}"`,
    `Authorization: Bearer ${fake}`,
    `Authorization: MediaBrowser Client="Cascade", Token="${fake}"`,
    `{"AccessToken":"${fake}"}`,
    `https://jon:${fake}@music.example.test/`,
  ]) assert.ok(!redactSecrets(s).includes(fake), s)
})

test('ordinary text is left alone, twice in a row', () => {
  for (const s of ['playMethod: DirectPlay   container: flac', 'http://h/Items?userId=u1&limit=50', 'token count 41']) {
    assert.equal(redactSecrets(s), s)
    assert.equal(redactSecrets(s), s, 'global regexes keep no state between calls')
  }
})
