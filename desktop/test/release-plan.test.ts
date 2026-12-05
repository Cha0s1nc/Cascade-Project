import { test } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import {
  bumpOf, isBeta, platformListOf, platformsFromFiles, bumpVersion, nextBetaNumber, planRelease, versionsFor,
  PLATFORM_FILES, platformOfFile, markerLines,
} from '../src/core/release-plan.ts'
import type { PlanInput } from '../src/core/release-plan.ts'

// The workflows sit at the repo root, absent from a checkout of the desktop alone.
const WORKFLOW_DIR = new URL('../../.github/workflows/', import.meta.url)
const WORKFLOWS = existsSync(WORKFLOW_DIR) ? false : '.github/ is not in this checkout'

const base = (over: Partial<PlanInput>): PlanInput => ({
  event: 'push', branch: 'stable', messages: [], files: [], lastVersion: '2.2.0', tags: ['v2.2.0'],
  available: ['desktop', 'apple'], ...over,
})

test('bumpOf takes the biggest marker in the range, and only exact markers', () => {
  assert.equal(bumpOf(['fix', 'Release (x.x.X)']), 'patch')
  assert.equal(bumpOf(['Release (x.x.X)', 'Release (x.X.0)']), 'minor')
  assert.equal(bumpOf(['(X.0.0)', '(x.X.0)']), 'major')
  assert.equal(bumpOf(['(x.x.x) is not a marker', '(X.X.X)']), null)
  assert.equal(bumpOf([]), null)
})

test('isBeta reads [BETA] in any case', () => {
  assert.equal(isBeta(['Try the queue [beta]']), true)
  assert.equal(isBeta(['beta without brackets']), false)
})

test('platformListOf reads bracket lists and ignores brackets that are not platforms', () => {
  assert.deepEqual(platformListOf(['Release (x.x.X) [android, desktop]']), ['desktop', 'android'])
  assert.deepEqual(platformListOf(['[BETA] [apple]']), ['apple'])
  // [all] leaves out mac: it is built only when named (EXPLICIT_ONLY).
  assert.deepEqual(platformListOf(['[all]']), ['desktop', 'apple', 'android'])
  assert.deepEqual(platformListOf(['[all] [mac]']), ['desktop', 'mac', 'apple', 'android'])
  assert.deepEqual(platformListOf(['[Desktop]', 'and [apple]']), ['desktop', 'apple'])
  assert.deepEqual(platformListOf(['[BETA] [mac]']), ['mac'])
  assert.equal(platformListOf(['[BETA]', '[WIP] desktop', '[desktop, wip]']), null)
})

test('platformsFromFiles maps folders to apps, and docs or CI to nothing', () => {
  // apple/ builds iOS and tvOS; the native Mac app waits to be named.
  assert.deepEqual(platformsFromFiles(['apple/App/Sources/X.swift']), ['apple'])
  assert.deepEqual(platformsFromFiles(['apple/App/Mac/MacRootView.swift', 'desktop/renderer.js']), ['desktop', 'apple'])
  assert.deepEqual(platformsFromFiles(['desktop/renderer.js', 'android/app/build.gradle']), ['desktop', 'android'])
  assert.deepEqual(platformsFromFiles(['README.md', 'CHANGELOG.md', 'docs/plan.md', '.github/workflows/build.yml', 'LICENSE']), [])
  assert.deepEqual(platformsFromFiles(['desktop/src/core/queue.ts']), ['desktop'])
  assert.deepEqual(platformsFromFiles(['desktop/assets/icon.png']), ['desktop'])
  // The shared defaults ship inside the desktop build; the Apple apps get them
  // through the Swift copy in apple/, which counts there.
  assert.deepEqual(platformsFromFiles(['shared/tuning-defaults.json', 'shared/assets/icon.icns', 'shared/fixtures/offline-query.json']), ['desktop'])
  // The repo's own tools and the Workers build no app.
  assert.deepEqual(platformsFromFiles(['shared/scripts/release-plan.mjs', 'signaling/src/index.js', 'telemetry/schema.sql', 'server/x.cs']), [])
})

test('bumpVersion bumps and refuses anything but x.y.z', () => {
  assert.equal(bumpVersion('2.2.0', 'patch'), '2.2.1')
  assert.equal(bumpVersion('2.2.7', 'minor'), '2.3.0')
  assert.equal(bumpVersion('2.9.9', 'major'), '3.0.0')
  assert.throws(() => bumpVersion('2.2.0-b1', 'patch'))
})

test('nextBetaNumber continues after the highest beta of that base, drafts included', () => {
  assert.equal(nextBetaNumber('2.2.1', ['v2.2.0', 'v2.2.0-b3']), 1)
  assert.equal(nextBetaNumber('2.2.1', ['v2.2.1-b1', 'v2.2.1-b4', 'v12.2.1-b9']), 5)
})

test('stable push with a marker releases the changed platforms, as a draft', () => {
  const p = planRelease(base({ messages: ['Release (x.X.0)'], files: ['desktop/renderer.js'] }))
  assert.equal(p.mode, 'release')
  assert.equal(p.version, '2.3.0')
  assert.equal(p.tag, 'v2.3.0')
  assert.deepEqual(p.platforms, ['desktop'])
  assert.equal(p.publish, false)
  assert.equal(p.prerelease, false)
})

test('a platform list overrides the changed folders, and missing apps are dropped', () => {
  const p = planRelease(base({ messages: ['Release (x.x.X) [android, apple]'], files: ['desktop/renderer.js'] }))
  assert.deepEqual(p.platforms, ['apple'])
  assert.equal(planRelease(base({ messages: ['Release (x.x.X) [android]'] })).mode, 'none')
})

test('a lone empty trigger commit releases every app in the repo', () => {
  assert.deepEqual(planRelease(base({ messages: ['Release (x.x.X)'], files: [] })).platforms, ['desktop', 'apple'])
})

test('stable push without a marker only builds, and docs alone do nothing', () => {
  const p = planRelease(base({ messages: ['Fix a thing'], files: ['apple/App/Sources/X.swift'] }))
  assert.equal(p.mode, 'build')
  assert.deepEqual(p.platforms, ['apple'])
  // With the native Mac app in the repo, the same change still does not build it.
  assert.deepEqual(planRelease(base({ messages: ['Fix a thing'], files: ['apple/App/Sources/X.swift'], available: ['desktop', 'mac', 'apple'] })).platforms, ['apple'])
  assert.equal(p.version, '')
  assert.equal(planRelease(base({ messages: ['Docs'], files: ['README.md'] })).mode, 'none')
})

test('[BETA] on dev publishes a numbered prerelease; dev without it does nothing', () => {
  const p = planRelease(base({ branch: 'dev', messages: ['Try it [BETA] [desktop]'], tags: ['v2.2.0', 'v2.2.1-b1'] }))
  assert.equal(p.mode, 'beta')
  assert.equal(p.version, '2.2.1-b2')
  assert.equal(p.prerelease, true)
  assert.equal(p.publish, true)
  assert.deepEqual(p.platforms, ['desktop'])
  assert.equal(planRelease(base({ branch: 'dev', messages: ['Normal work'], files: ['desktop/renderer.js'] })).mode, 'none')
  assert.equal(planRelease(base({ branch: 'dev', messages: ['[BETA] (x.X.0)'] })).version, '2.3.0-b1')
})

test('other branches never release', () => {
  assert.equal(planRelease(base({ branch: 'feature/x', messages: ['Release (X.0.0) [BETA]'] })).mode, 'none')
})

test('manual runs are always drafts: test build, release or beta', () => {
  const d = (dispatch: PlanInput['dispatch']) => planRelease(base({ event: 'workflow_dispatch', branch: 'dev', dispatch }))
  const build = d({})
  assert.equal(build.mode, 'build')
  assert.deepEqual(build.platforms, ['desktop', 'apple'])
  const rel = d({ bump: 'patch', platforms: 'apple' })
  assert.equal(rel.mode, 'release')
  assert.equal(rel.version, '2.2.1')
  assert.deepEqual(rel.platforms, ['apple'])
  assert.equal(rel.publish, false)
  const beta = d({ beta: true, platforms: 'desktop' })
  assert.equal(beta.mode, 'beta')
  assert.equal(beta.publish, false)
  assert.equal(beta.version, '2.2.1-b1')
  assert.equal(d({ platforms: 'nonsense' }).mode, 'none')
})

test('versionsFor takes the new version for rebuilt apps and the old one for carried ones', () => {
  assert.deepEqual(versionsFor({ version: '2.3.1', rebuilt: ['android'], carried: ['desktop', 'apple'],
    previous: { desktop: '2.3.0', apple: '2.3.0' }, previousVersion: '2.3.0' }),
  { desktop: '2.3.0', apple: '2.3.0', android: '2.3.1' })
  // Before versions.json existed, the desktop version was the release's own.
  assert.deepEqual(versionsFor({ version: '2.3.0', rebuilt: ['apple'], carried: ['desktop'], previous: null, previousVersion: '2.2.0' }),
    { desktop: '2.2.0', apple: '2.3.0' })
  // A garbage entry is dropped, not copied.
  assert.deepEqual(versionsFor({ version: '2.3.1', rebuilt: [], carried: ['apple'], previous: { apple: '../x' }, previousVersion: '2.3.0' }), {})
})

test('markers in a commit body do nothing: only the first line counts', () => {
  const explained = 'Rework the release workflow\n\ndev: a [BETA] commit publishes a prerelease; a Release (x.x.X) [desktop] marker releases.'
  assert.equal(planRelease(base({ branch: 'dev', messages: [explained], files: ['desktop/renderer.js'] })).mode, 'none')
  const stable = planRelease(base({ messages: [explained], files: ['desktop/renderer.js'] }))
  assert.equal(stable.mode, 'build')
  assert.equal(planRelease(base({ branch: 'dev', messages: ['Try the queue [BETA]\n\nbody'] })).mode, 'beta')
})

test('a mac-only beta on dev builds just the native Mac app, without carry-over of anything else', () => {
  const p = planRelease(base({ branch: 'dev', messages: ['Try the native app [BETA] [mac]'], available: ['desktop', 'mac', 'apple'] }))
  assert.equal(p.mode, 'beta')
  assert.deepEqual(p.platforms, ['mac'])
  assert.equal(p.publish, true)
  // Without the app folder, mac is not wanted at all.
  assert.equal(planRelease(base({ branch: 'dev', messages: ['[BETA] [mac]'] })).mode, 'none')
})

test('a manual run can pick mac', () => {
  const d = (dispatch: PlanInput['dispatch']) => planRelease(base({ event: 'workflow_dispatch', branch: 'dev', available: ['desktop', 'mac', 'apple'], dispatch }))
  assert.deepEqual(d({ platforms: 'mac' }).platforms, ['mac'])
  assert.deepEqual(d({ platforms: 'desktop, mac' }).platforms, ['desktop', 'mac'])
  // "all" and the empty default leave it out, like every other implicit choice.
  assert.deepEqual(d({}).platforms, ['desktop', 'apple'])
  assert.deepEqual(d({ platforms: 'all' }).platforms, ['desktop', 'apple'])
})

test('mac is built only when named: not by a lone marker, [all] or apple/ changes', () => {
  const all = ['desktop', 'mac', 'apple'] as const
  const stable = (messages: string[], files: string[] = []) => planRelease(base({ messages, files, available: [...all] }))
  assert.deepEqual(stable(['Release (x.x.X)']).platforms, ['desktop', 'apple'])
  assert.deepEqual(stable(['Release (x.x.X) [all]']).platforms, ['desktop', 'apple'])
  assert.deepEqual(stable(['Release (x.x.X)'], ['apple/App/Mac/X.swift']).platforms, ['apple'])
  assert.deepEqual(stable(['Release (x.x.X) [desktop, mac]']).platforms, ['desktop', 'mac'])
  assert.deepEqual(stable(['Release (x.x.X) [all, mac]']).platforms, ['desktop', 'mac', 'apple'])
})

test('flutter is built only when named, until 2.5', () => {
  const all = ['desktop', 'apple', 'flutter'] as const
  const stable = (messages: string[], files: string[] = []) => planRelease(base({ messages, files, available: [...all] }))
  assert.deepEqual(stable(['Release (x.X.0) [all]']).platforms, ['desktop', 'apple'])
  assert.deepEqual(stable(['Release (x.X.0) [desktop, flutter]']).platforms, ['desktop', 'flutter'])
  assert.equal(stable(['Fix'], ['flutter/lib/main.dart']).mode, 'none')
  const manual = planRelease(base({ event: 'workflow_dispatch', branch: 'dev', available: [...all], dispatch: { platforms: 'flutter' } }))
  assert.deepEqual([manual.mode, manual.platforms], ['build', ['flutter']])
})

test('versionsFor carries each Mac build over on its own', () => {
  // Electron rebuilt, native carried: the native version stays the old one.
  assert.deepEqual(versionsFor({ version: '2.4.1', rebuilt: ['desktop'], carried: ['mac', 'apple'],
    previous: { desktop: '2.4.0', mac: '2.3.9', apple: '2.4.0' }, previousVersion: '2.4.0' }),
  { desktop: '2.4.1', mac: '2.3.9', apple: '2.4.0' })
  // Native rebuilt, Electron carried.
  assert.deepEqual(versionsFor({ version: '2.4.1', rebuilt: ['mac'], carried: ['desktop'],
    previous: { desktop: '2.4.0', mac: '2.4.0' }, previousVersion: '2.4.0' }),
  { desktop: '2.4.0', mac: '2.4.1' })
  // No native build in the last release: nothing is invented for it, and the
  // old-release fallback to the tag is only for desktop.
  assert.deepEqual(versionsFor({ version: '2.4.1', rebuilt: ['desktop'], carried: ['mac'], previous: { desktop: '2.4.0' }, previousVersion: '2.4.0' }),
    { desktop: '2.4.1' })
})

test('platformOfFile tells the native Mac DMG from the Electron one', () => {
  assert.equal(platformOfFile('Cascade-Native-2.4.0.dmg'), 'mac')
  assert.equal(platformOfFile('Cascade-Native-2.4.0-b1.dmg'), 'mac')
  assert.equal(platformOfFile('Cascade-2.4.0-arm64.dmg'), 'desktop')
  assert.equal(platformOfFile('Cascade-2.0.1.dmg'), 'desktop')
  assert.equal(platformOfFile('Cascade-Native-2.4.0.dmg.blockmap'), null)
  assert.equal(platformOfFile('MyCascade-Native-2.4.0.dmg'), 'desktop')
})

test('platformOfFile files the Flutter app under flutter, never desktop', () => {
  assert.equal(platformOfFile('Cascade-Flutter-Setup-x64.exe'), 'flutter')
  assert.equal(platformOfFile('Cascade-Flutter-amd64.deb'), 'flutter')
  assert.equal(platformOfFile('Cascade-Flutter-linux-x64.tar.gz'), 'flutter')
  assert.equal(platformOfFile('Cascade.Setup.2.5.0.exe'), 'desktop')
  assert.equal(platformOfFile('cascade_2.5.0_amd64.deb'), 'desktop')
})

test('platformOfFile sorts release files by platform and ignores the rest', () => {
  assert.equal(platformOfFile('Cascade-2.3.1-arm64.dmg'), 'desktop')
  assert.equal(platformOfFile('Cascade-2.3.1-tvOS.ipa'), 'apple')
  assert.equal(platformOfFile('Cascade-2.3.1-iOS.xcarchive.zip'), 'apple')
  assert.equal(platformOfFile('versions.json'), null)
  assert.equal(platformOfFile('Cascade-2.3.1.dmg.blockmap'), null)
})

test("build.yml's carry-over patterns match PLATFORM_FILES", { skip: WORKFLOWS }, () => {
  const yml = readFileSync(new URL('build.yml', WORKFLOW_DIR), 'utf8')
  for (const [p, patterns] of Object.entries(PLATFORM_FILES)) {
    // The leading space keeps "mac)" from matching inside "desktop)" and the like.
    const m = yml.match(new RegExp(`\\s${p}\\)\\s+PATTERNS=\\(([^)]*)\\)`))
    assert.ok(m, `no PATTERNS line for ${p} in build.yml`)
    assert.deepEqual(m[1].split(/\s+/).filter(Boolean).map(s => s.replace(/'/g, '')), patterns)
  }
})

test('markerLines finds release and beta markers, and nothing else', () => {
  assert.deepEqual(markerLines(['Fix the queue', 'Try it [beta]', 'Bump to Release (X.0.0)', 'Mentions x.x.X loosely', '(x.X.0)']),
    ['Try it [beta]', 'Bump to Release (X.0.0)', '(x.X.0)'])
  assert.deepEqual(markerLines([]), [])
})

test('the workflows keep the native Mac DMG out of desktop, and give it its own platform', { skip: WORKFLOWS }, () => {
  const read = (f: string) => readFileSync(new URL(f, WORKFLOW_DIR), 'utf8')
  const build = read('build.yml')
  const publish = read('publish.yml')
  // desktop's *.dmg matches the native file, so both places that fetch it drop it afterwards.
  assert.match(build, /rm -f carried\/desktop\/Cascade-Native-\*/)
  assert.match(publish, /rm -f "up\/desktop\/\$VERSION"\/Cascade-Native-\*/)
  // The release job copies the native DMG as mac, not as part of desktop.
  assert.match(build, /case "\$\{f##\*\/\}" in Cascade-Native-\*\|Cascade-Flutter-\*\) ;;/)
  assert.match(build, /cp artifacts\/Cascade-Native-\*\.dmg release\//)
  // The job exists, is gated on the plan's mac output, and the release waits for it.
  assert.match(build, /build-mac-native:\n    needs: setup\n    if: needs\.setup\.outputs\.mac == 'true'/)
  assert.match(build, /needs: \[setup, test, build-windows, build-mac, build-mac-native,/)
})

test('the workflows keep the Flutter files out of desktop, and give them their own platform', { skip: WORKFLOWS }, () => {
  const read = (f: string) => readFileSync(new URL(f, WORKFLOW_DIR), 'utf8')
  const build = read('build.yml')
  const publish = read('publish.yml')
  // desktop's *.exe and *.deb match the Flutter files, so both places that fetch them drop them.
  assert.match(build, /rm -f carried\/desktop\/Cascade-Native-\* carried\/desktop\/Cascade-Flutter-\*/)
  assert.match(publish, /rm -f "up\/desktop\/\$VERSION"\/Cascade-Native-\* "up\/desktop\/\$VERSION"\/Cascade-Flutter-\*/)
  assert.match(build, /cp artifacts\/Cascade-Flutter-\* release\//)
  // desktop's *.dmg loop skips the Flutter Mac DMG as well as the native one.
  assert.match(build, /for f in artifacts\/\*\.dmg; do\n\s+case "\$\{f##\*\/\}" in Cascade-Native-\*\|Cascade-Flutter-\*\) ;;/)
  assert.match(build, /build-flutter:\n    needs: setup\n    if: needs\.setup\.outputs\.flutter == 'true'/)
  assert.match(build, /needs: \[setup, test, build-windows, build-mac, build-mac-native, build-linux, build-apple, build-android, build-flutter\]/)
})
