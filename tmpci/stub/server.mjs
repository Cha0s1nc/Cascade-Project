// A stand-in Jellyfin for the iOS simulator checks. Keeps Jellyfin's rule that a
// sign-in under a device id ends every other session with that device id.
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import crypto from 'node:crypto'
const dir = path.dirname(new URL(import.meta.url).pathname)
const port = +(process.env.PORT || 8096), LATENCY = +(process.env.LATENCY || 0), KBPS = +(process.env.KBPS || 0)
const log = m => fs.appendFileSync(process.env.LOG || '/tmp/stub.log', `${new Date().toISOString().slice(11, 23)} ${m}\n`)
const A = [['Tidewater','The Low Harbors',2021],['Paper Lanterns','Mina Arroyo',2019],['Static Garden','Foxglove Radio',2023],['Night Ferry','Orrin Vale',2017],['Dry Lightning','Salt & Cedar',2024],['Soft Machines Hum','Kepler Lane',2020]]
const T = [['Harbor Lights','Undertow'],['Kite String','Folded Map'],['Greenhouse Signal','Moss on the Dial'],['Last Crossing','Engine Room Waltz'],['Heat Haze','Copper Sky'],['Idle Current','A Very Long Song Title That Keeps Going Past the Edge']]
const tick = 10_000_000, ud = {}
const artists = A.map((a, i) => ({ Id: 'ar' + i, Name: a[1], Type: 'MusicArtist', ImageTags: { Primary: 'x' } }))
const albums = A.map((a, i) => ({ Id: 'al' + i, Name: a[0], Type: 'MusicAlbum', AlbumArtist: a[1], AlbumArtists: [{ Id: 'ar' + i, Name: a[1] }], ProductionYear: a[2], ImageTags: { Primary: 'x' }, ChildCount: 2 }))
const songs = A.flatMap((a, i) => T[i].map((t, k) => ({ Id: 's' + (i * 2 + k), Name: t, Type: 'Audio', MediaType: 'Audio', Album: a[0], AlbumId: 'al' + i, AlbumArtist: a[1], Artists: [a[1]], ArtistItems: [{ Id: 'ar' + i, Name: a[1] }], AlbumArtists: [{ Id: 'ar' + i, Name: a[1] }], IndexNumber: k + 1, RunTimeTicks: 24 * tick, DateCreated: '2026-12-0' + (i + 1) + 'T00:00:00.0000000Z', ProductionYear: a[2] })))
const pls = [{ Id: 'pl0', Name: 'Late Night Drive', ids: [6, 0, 8, 2, 10, 4, 7, 1, 9, 3, 11, 5], art: 'al3' }, { Id: 'pl1', Name: 'Kitchen Songs', ids: [3, 9, 5, 1], art: 'al1' }, { Id: 'pl2', Name: 'Short ones', ids: [0, 2, 4], art: 'al2' }]
const plItem = p => ({ Id: p.Id, Name: p.Name, Type: 'Playlist', ChildCount: p.ids.length, ImageTags: { Primary: 'x' }, Overview: '' })
const users = { jon: 'u-jon', sam: 'u-sam' }, tokens = new Map() // token -> {user, device}
const item = id => { const x = [...songs, ...albums, ...artists, ...pls.map(plItem)].find(x => x.Id === id); return x && { ...x, UserData: ud[id] || { IsFavorite: false, PlayCount: 0, Played: false } } }
const list = a => ({ Items: a.map(x => item(x.Id) || x), TotalRecordCount: a.length, StartIndex: 0 })
const played = []
http.createServer(async (q, s) => {
  const u = new URL(q.url, 'http://x'), p = u.pathname, g = k => [...u.searchParams].find(([n]) => n.toLowerCase() === k.toLowerCase())?.[1]
  const auth = q.headers.authorization || '', token = /Token="([^"]+)"/.exec(auth)?.[1] || g('ApiKey'), device = /DeviceId="([^"]+)"/.exec(auth)?.[1]
  const json = (o, c = 200) => { s.writeHead(c, { 'Content-Type': 'application/json' }); s.end(JSON.stringify(o)) }
  const none = (c = 204) => { s.writeHead(c); s.end() }
  let body = ''; for await (const c of q) body += c
  if (LATENCY) await new Promise(r => setTimeout(r, LATENCY))
  const say = !/Images|Progress/.test(p); if (say) log(`${q.method} ${p} ${q.headers.range || ''} ${tokens.get(token)?.user || '-'}`)
  if (p === '/System/Ping') return json('ok')
  if (p === '/System/Info/Public') return json({ Id: 'srv', ServerName: 'Stub', Version: '10.11.11' })
  if (p === '/Branding/Configuration') return json({ LoginDisclaimer: '' })
  if (p === '/QuickConnect/Enabled') return json(false)
  if (p === '/Users/AuthenticateByName') {
    const { Username } = JSON.parse(body); const id = users[Username?.toLowerCase()]; if (!id) return json('Invalid username or password', 401)
    for (const [t, v] of tokens) if (v.device === device) { tokens.delete(t); log(`ENDED session of ${v.user} on ${device}`) }
    const t = crypto.randomBytes(16).toString('hex'); tokens.set(t, { user: Username.toLowerCase(), device }); log(`SIGNIN ${Username} on ${device}`)
    return json({ AccessToken: t, User: { Id: id, Name: Username[0].toUpperCase() + Username.slice(1).toLowerCase() } })
  }
  if (!tokens.has(token)) { log(`401 ${p}`); return none(401) }
  const me = tokens.get(token).user
  if (p === '/Sessions/Logout') { tokens.delete(token); log(`LOGOUT ${me}`); return none() }
  let m
  if (m = /^\/Items\/([^/]+)\/Images\//.exec(p)) { const id = m[1], a = pls.find(x => x.Id === id)?.art || id.replace('ar', 'al'); const f = `${dir}/art/${a}.jpg`; if (!fs.existsSync(f)) return none(404); s.writeHead(200, { 'Content-Type': 'image/jpeg', 'Cache-Control': 'public' }); return s.end(fs.readFileSync(f)) }
  if (m = /^\/Items\/([^/]+)\/PlaybackInfo/.exec(p)) return json({ PlaySessionId: 'ps' + Date.now(), MediaSources: [{ Id: m[1], Container: 'flac', SupportsDirectPlay: true, MediaStreams: [] }] })
  if (m = /^\/Audio\/([^/]+)\/stream|^\/Items\/([^/]+)\/Download/.exec(p)) {
    const d = fs.readFileSync(`${dir}/audio/${m[1] || m[2]}.flac`); const r = /bytes=(\d+)-(\d*)/.exec(q.headers.range || ''); const a = r ? +r[1] : 0, b = r && r[2] ? Math.min(+r[2], d.length - 1) : d.length - 1
    const h = { 'Content-Type': 'audio/flac', 'Accept-Ranges': 'bytes', 'Content-Length': b - a + 1 }; if (r) h['Content-Range'] = `bytes ${a}-${b}/${d.length}`
    s.writeHead(r ? 206 : 200, h); const part = d.subarray(a, b + 1); if (!KBPS) return s.end(part)
    for (let i = 0; i < part.length && !s.destroyed; i += KBPS * 25) { s.write(part.subarray(i, i + KBPS * 25)); await new Promise(r => setTimeout(r, 200)) } return s.end()
  }
  if (p.startsWith('/CascadeServer') || p.startsWith('/CascadeLyrics') || p.endsWith('/Lyrics')) return none(404)
  if (p.startsWith('/Sessions/Playing')) { if (p === '/Sessions/Playing') played.unshift(JSON.parse(body).ItemId); return none() }
  if (p === '/Sessions') return json([])
  if (p.startsWith('/Sessions/')) return none()
  if (m = /^\/Users\/([^/]+)$/.exec(p)) return json({ Id: users[me], Name: me[0].toUpperCase() + me.slice(1), Policy: { IsAdministrator: me === 'jon', EnableContentDeletion: false, EnableMediaPlayback: true } })
  if (m = /^\/UserFavoriteItems\/(.+)$/.exec(p)) { ud[m[1]] = { ...(ud[m[1]] || {}), IsFavorite: q.method === 'POST' }; return json(ud[m[1]]) }
  if (p === '/UserViews') return json(list([{ Id: 'lib', Name: 'Music', Type: 'CollectionFolder', CollectionType: 'music' }]))
  if (p === '/Items/Counts') return json({ SongCount: songs.length, AlbumCount: albums.length, ArtistCount: artists.length })
  if (p === '/MusicGenres') return json(list(['Ambient', 'Dream Pop', 'Folk', 'Shoegaze'].map((n, i) => ({ Id: 'ge' + i, Name: n, Type: 'MusicGenre' }))))
  if (p.startsWith('/Artists')) return json(p.includes('Similar') ? list([]) : list(artists))
  if (m = /^\/Playlists\/([^/]+)\/Items(.*)$/.exec(p)) { const pl = pls.find(x => x.Id === m[1]); if (q.method === 'GET') return json({ Items: pl.ids.map(i => ({ ...item('s' + i), PlaylistItemId: 's' + i })), TotalRecordCount: pl.ids.length })
    if (q.method === 'DELETE') pl.ids = pl.ids.filter(i => !g('entryIds').split(',').includes('s' + i)); return none() }
  if (m = /^\/Playlists\/([^/]+)$/.exec(p)) return q.method === 'GET' ? json({ OpenAccess: false }) : none()
  if ((m = /^\/Items\/([^/]+)$/.exec(p)) && m[1] !== 'Latest') { const x = item(m[1]); return x ? json(x) : none(404) }
  if (p === '/Items/Latest') return json([])
  if (p === '/Items') {
    const ty = g('includeItemTypes') || '', par = g('parentId'), ids = g('ids'), lim = g('limit'), st = +(g('startIndex') || 0); let r
    if (ids) r = ids.split(',').map(item).filter(Boolean)
    else if (par?.startsWith('al')) r = songs.filter(x => x.AlbumId === par)
    else r = [...(ty.includes('Audio') ? songs : []), ...(ty.includes('MusicAlbum') ? albums : []), ...(ty.includes('MusicArtist') ? artists : []), ...(ty.includes('Playlist') ? pls.map(plItem) : [])]
    const ar = g('artistIds') || g('albumArtistIds'); if (ar) r = r.filter(x => (x.AlbumArtists || []).some(a => a.Id === ar))
    if (g('isFavorite') === 'true' || /IsFavorite/.test(g('filters') || '')) r = r.filter(x => ud[x.Id]?.IsFavorite)
    if (/IsPlayed/.test(g('filters') || '') || g('isPlayed') === 'true') r = songs.slice(0, 7).map((x, i) => ({ ...item(x.Id), UserData: { PlayCount: 9 - i, Played: true, IsFavorite: false, LastPlayedDate: new Date(Date.now() - i * 9 * 3600e3).toISOString() } }))
    const t = g('searchTerm'); if (t) r = r.filter(x => x.Name.toLowerCase().includes(t.toLowerCase()))
    if (/^SortName/.test(g('sortBy') || '')) r = [...r].sort((a, b) => a.Name.localeCompare(b.Name))
    const n = r.length; r = lim != null ? r.slice(st, st + +lim) : r.slice(st)
    return json({ Items: r.map(x => x.UserData ? x : item(x.Id)), TotalRecordCount: n, StartIndex: st })
  }
  if (/InstantMix$/.test(p)) return json(list(songs))
  return json({ Items: [], TotalRecordCount: 0 })
}).listen(port, () => console.log('stub on ' + port))
