// Downloads: what is saved on this device, by album, with what is still
// coming in, the space it takes, and remove.
import 'package:flutter/material.dart';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/disk_space.dart';
import 'package:cascade/core/downloads.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/offline_index.dart';
import 'package:cascade/ui/glass_button.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/widgets.dart';

/// A downloaded song as the app's model, with or without a server.
Song downloadedSong(Jellyfin? j, Item i) =>
    j?.song(i) ??
    Song(
      i['Name'] as String? ?? '',
      i['AlbumArtist'] as String? ?? '',
      i['Album'] as String? ?? '',
      i['ProductionYear'] as int? ?? 0,
      ((i['RunTimeTicks'] as num? ?? 0) / 1e7).round(),
      artFor(i['Id'] as String),
      id: i['Id'] as String,
      albumId: i['AlbumId'] as String?,
      track: i['IndexNumber'] as int? ?? 0,
    );

String _size(int bytes) => bytes >= 1 << 30 ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB' : '${(bytes / (1 << 20)).round()} MB';

class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final d = DownloadsScope.of(context);
    final j = LibraryScope.of(context).jf;
    final songs = [for (final i in d.items) downloadedSong(j, i)];
    final albums = <String, List<Song>>{};
    for (final s in songs) {
      albums.putIfAbsent(s.album, () => []).add(s);
    }
    for (final l in albums.values) {
      l.sort((a, b) => a.disc != b.disc ? a.disc - b.disc : a.track - b.track);
    }
    final all = [for (final l in albums.values) ...l];
    final videos = d.videoDownloads;
    return PageScroll(
      slivers: [
        SliverToBoxAdapter(
          child: PageHeader(
            'Downloads',
            voice: songs.isEmpty
                ? 'Download albums and songs from their menus to play them anywhere.'
                : '${songs.length} ${songs.length == 1 ? 'song' : 'songs'}, ${_size(d.bytes)} on this device',
            actions: [
              Pill('Play', icon: Icons.play_arrow_rounded, onTap: all.isEmpty ? null : () => playAll(PlayerScope.read(context), all, 'Downloads')),
              Pill(
                'Shuffle',
                icon: Icons.shuffle_rounded,
                primary: false,
                onTap: all.isEmpty ? null : () => playAll(PlayerScope.read(context), all, 'Downloads', shuffle: true),
              ),
            ],
          ),
        ),
        if (d.current != null)
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.only(bottom: 20),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: K.surface, borderRadius: BorderRadius.circular(12)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Downloading ${d.index.tracks[d.current]?.item['Name'] ?? ''}, ${pendingTrackIds(d.index).length} left',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ts(13, w: FontWeight.w600),
                        ),
                      ),
                      // Stops everything still to come; what has landed stays.
                      Pill('Cancel', primary: false, onTap: d.cancelAll),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: d.progress, color: K.accent, backgroundColor: K.line, minHeight: 3),
                ],
              ),
            ),
          ),
        if (d.error != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(d.error!, style: ts(13, c: K.error)),
            ),
          ),
        // What the server turned down stays asked for until tried or removed.
        if (d.failed.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Not downloaded: ${[for (final id in d.failed.keys) d.index.tracks[id]?.item['Name'] ?? id].join(', ')}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ts(13, c: K.text2),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Pill('Try again', onTap: d.retryFailed),
                  const SizedBox(width: 8),
                  Pill('Remove', primary: false, onTap: () => d.remove(d.failed.keys.toList())),
                ],
              ),
            ),
          ),
        if (d.index.playsHeld) const SliverToBoxAdapter(child: _HeldPlays()),
        SliverToBoxAdapter(child: _Storage(d)),
        if (songs.isEmpty && videos.isEmpty)
          SliverToBoxAdapter(
            child: Empty(
              'Nothing downloaded yet. Download albums and playlists from their pages\nto play them without the server.',
              icon: Icons.download_outlined,
              action: ('Browse albums', () => NavScope.read(context).show('albums')),
            ),
          ),
        for (final MapEntry(key: album, value: list) in albums.entries) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 18, bottom: 6),
              child: Row(
                children: [
                  Cover(list.first.art, image: list.first.image, size: 44, radius: 8),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(album.isEmpty ? 'Songs' : album, style: ts(15, w: FontWeight.w600)),
                        Text(list.first.artist, style: ts(12, c: K.text3)),
                      ],
                    ),
                  ),
                  IconBtn(Icons.delete_outline_rounded, 'Remove download', () => d.remove(list.map((s) => s.id))),
                ],
              ),
            ),
          ),
          SliverList.builder(
            itemCount: list.length,
            itemBuilder: (c, i) => TrackRow(list[i], index: i + 1, queue: list, cols: TrackCols.artist, source: album),
          ),
        ],
        if (videos.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SectionTitle('Movies and TV')),
          SliverList.builder(
            itemCount: videos.length,
            itemBuilder: (c, i) {
              final v = videos[i].item;
              final id = v['Id'] as String;
              final p = collectionProgress(d.index, id);
              final kind = switch (v['Type']) {
                'Movie' => 'Movie',
                'Series' => 'Show',
                'Season' => '${v['SeriesName'] ?? 'Show'} · season',
                _ => '${v['SeriesName'] ?? 'Show'} · episode',
              };
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Cover(artFor(id), image: j?.image(id, (v['ImageTags'] as Map?)?['Primary'] as String?, width: 200), size: 44, radius: 8),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(v['Name'] as String? ?? '', style: ts(14, w: FontWeight.w600)),
                          Text(
                            [
                              kind,
                              if (p.total > 1) '${p.done} of ${p.total}' else if (p.done < p.total) d.overLimit.contains(id) ? 'waiting for room' : 'coming in',
                              _size(collectionBytes(d.index, id).round()),
                            ].join(' · '),
                            style: ts(12, c: K.text3),
                          ),
                        ],
                      ),
                    ),
                    VideoDownloadButton(v, small: true),
                  ],
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}

/// Plays made offline that were not sent, because something was played on
/// the account elsewhere meanwhile: add them anyway, or drop them.
class _HeldPlays extends StatefulWidget {
  const _HeldPlays();

  @override
  State<_HeldPlays> createState() => _HeldPlaysState();
}

class _HeldPlaysState extends State<_HeldPlays> {
  bool _busy = false;

  Future<void> _do(Future<void> Function() work) async {
    setState(() => _busy = true);
    try {
      await work();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = LibraryScope.of(context);
    final n = DownloadsScope.of(context).index.plays.length;
    final plays = '$n ${n == 1 ? 'play' : 'plays'}';
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: K.surface, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$plays from while you were offline ${n == 1 ? 'was' : 'were'} not added to your history, because something was played on this account elsewhere meanwhile.'
              '${lib.offline ? ' You can add ${n == 1 ? 'it' : 'them'} once Offline Mode is off.' : ''}',
              style: ts(13, c: K.text2),
            ),
          ),
          const SizedBox(width: 12),
          Pill(
            'Add to history',
            onTap: _busy || lib.offline || lib.jf == null
                ? null
                : () => _do(() async {
                    final all = await lib.catchUp!.addHeld(lib.jf!);
                    if (!context.mounted) return;
                    toast(context, all ? 'Added $plays to your history.' : 'Some plays could not be sent yet. They go when the server answers.', error: !all);
                  }),
          ),
          const SizedBox(width: 8),
          Pill(
            'Discard',
            primary: false,
            onTap: _busy
                ? null
                : () => _do(() async {
                    if (!await confirm(context, 'Discard $plays?', '${n == 1 ? 'It' : 'They'} will not be added to your history.', 'Discard')) return;
                    await lib.catchUp!.discardHeld(lib.jf);
                  }),
          ),
        ],
      ),
    );
  }
}

/// What the downloads take, the limit, the room left on the disk, and what
/// is waiting because of the limit.
class _Storage extends StatefulWidget {
  const _Storage(this.d);
  final Downloads d;

  @override
  State<_Storage> createState() => _StorageState();
}

class _StorageState extends State<_Storage> {
  int? _free;
  num? _at;

  /// Asked again only once the downloads take another 100 MB, not on every
  /// chunk that comes in.
  void _ask() {
    final used = widget.d.bytes;
    if (_at != null && (used - _at!).abs() < 100 << 20) return;
    _at = used;
    freeSpace(widget.d.path).then((f) => mounted ? setState(() => _free = f) : null);
  }

  @override
  Widget build(BuildContext context) {
    _ask();
    final d = widget.d;
    final limit = d.limitBytes(), waiting = d.overLimit.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              if (d.bytes > 0) 'Downloads use ${_size(d.bytes)}',
              if (limit != null) 'limit ${_size(limit.round())}',
              if (_free case final f?) '${_size(f)} free on this disk',
            ].join(' · '),
            style: ts(12, c: K.text3),
          ),
          if (waiting > 0) ...[
            const SizedBox(height: 6),
            Text(
              '$waiting ${waiting == 1 ? 'download is' : 'downloads are'} waiting: your storage limit is reached. Raise it in Settings, or remove something.',
              style: ts(13, c: K.text2),
            ),
          ],
        ],
      ),
    );
  }
}

/// Start downloading [songs], saying so. [collectionId] is the album or
/// playlist they were picked from, kept as one collection.
Future<void> download(BuildContext context, List<Song> songs, {String? collectionId}) async {
  final lib = LibraryScope.read(context);
  final j = lib.jf;
  if (j == null || songs.isEmpty) return;
  if (!lib.mayDownload) return toast(context, 'Your server does not allow downloads for this account.', error: true);
  toast(context, 'Downloading ${songs.length == 1 ? songs.first.title : '${songs.length} songs'}');
  try {
    await DownloadsScope.read(context).add(
      j,
      songs,
      collection: collectionId == null ? null : await lib.item(collectionId),
      views: [...lib.musicLibs, ...lib.movieLibs, ...lib.showLibs],
      user: {'Id': j.userId, 'Name': j.userName, 'Policy': lib.policy},
    );
  } catch (e) {
    if (context.mounted) toast(context, 'Could not download: $e', error: true);
  }
}

/// Start downloading a movie, an episode, a season or a show, saying so.
Future<void> downloadVideo(BuildContext context, Item item) async {
  final lib = LibraryScope.read(context), d = DownloadsScope.read(context);
  final j = lib.jf;
  if (j == null) return;
  if (lib.offline) return toast(context, 'Downloading needs your server. Turn Offline Mode off first.', error: true);
  if (!lib.mayDownload) return toast(context, 'This account is not allowed to download. An admin can turn it on in the Jellyfin dashboard.', error: true);
  toast(context, 'Downloading ${item['Name'] ?? 'it'}');
  try {
    await d.addVideo(j, item, views: [...lib.musicLibs, ...lib.movieLibs, ...lib.showLibs], user: {'Id': j.userId, 'Name': j.userName, 'Policy': lib.policy});
  } on StateError catch (e) {
    if (context.mounted) toast(context, e.message, error: true);
  } catch (e) {
    if (context.mounted) toast(context, 'Could not download: $e', error: true);
  }
}

/// What a video download is doing, for its button's tooltip.
String _videoProgress(Downloads d, OfflineCollection c) {
  final p = collectionProgress(d.index, c.item['Id'] as String);
  // A re-encode says so: it is the server's GPU for a while, and slower.
  final now = d.current != null && c.trackIds.contains(d.current)
      ? ' · ${(d.progress * 100).round()}%${d.outcome == 'reencode' ? ' · converting on the server' : ''}'
      : '';
  final bad = c.trackIds.where(d.failed.containsKey).length;
  if (c.trackIds.any(d.overLimit.contains) && now.isEmpty) return '${p.done} of ${p.total} downloaded, waiting: storage limit reached';
  if (bad > 0) return '${p.done} of ${p.total} downloaded$now, $bad failed (see Downloads)';
  return p.total == 1 ? 'Downloading$now' : 'Downloading ${p.done} of ${p.total}$now';
}

/// A movie's, show's or season's download button (an episode's with
/// [small]): Download; while it comes in, Stop; once here, Downloaded,
/// which removes it (asking first). Offline it can only remove.
class VideoDownloadButton extends StatelessWidget {
  const VideoDownloadButton(this.item, {super.key, this.small = false});
  final Item item;
  final bool small;

  Widget _btn(IconData icon, String tip, VoidCallback? onTap, {Color? color}) =>
      small ? IconBtn(icon, tip, onTap, color: color, size: 16) : GlassBtn(icon, tip, onTap, color: color);

  @override
  Widget build(BuildContext context) {
    final d = DownloadsScope.of(context);
    final lib = LibraryScope.of(context);
    final id = item['Id'] as String? ?? '';
    final mine = collectionOf(d.index, id);
    if (mine != null) {
      final p = collectionProgress(d.index, id);
      if (p.done < p.total) return _btn(Icons.close_rounded, '${_videoProgress(d, mine)}. Stop and remove it', () => d.removeCollections([id]));
      return _btn(Icons.download_done_rounded, 'Downloaded: remove the download', color: K.accent, () async {
        if (!await confirm(
          context,
          'Remove the download?',
          '${item['Name'] ?? 'This'} will no longer play without the server. It stays on the server.',
          'Remove',
        )) {
          return;
        }
        await d.removeCollections([id]);
      });
    }
    // An episode held by its season's or show's download.
    if (small && (d.has(id) || d.waiting(id))) {
      return Padding(
        padding: const EdgeInsets.all(6),
        child: Tooltip(
          message: d.has(id) ? 'Downloaded with its season or show' : 'Downloading with its season or show',
          child: Icon(d.has(id) ? Icons.download_done_rounded : Icons.downloading_rounded, size: 16, color: d.has(id) ? K.accent : K.text3),
        ),
      );
    }
    if (lib.offline || !lib.mayDownload || lib.local != null) return const SizedBox.shrink();
    return _btn(Icons.download_outlined, 'Download to watch without a connection', () => downloadVideo(context, item));
  }
}

/// A downloaded show's switch for fetching new episodes as they arrive.
class FollowShowButton extends StatelessWidget {
  const FollowShowButton(this.seriesId, {super.key});
  final String seriesId;

  @override
  Widget build(BuildContext context) {
    final d = DownloadsScope.of(context);
    if (collectionOf(d.index, seriesId) == null) return const SizedBox.shrink();
    final on = d.following(seriesId);
    final lib = LibraryScope.read(context);
    return GlassBtn(
      Icons.update_rounded,
      on ? 'Downloading new episodes as they arrive: turn off' : 'Download new episodes as they arrive',
      color: on ? K.accent : null,
      () async {
        await d.setFollowing(seriesId, !on);
        if (!on && lib.jf != null && !lib.offline) d.syncFollowed(lib.jf!).ignore();
      },
    );
  }
}
