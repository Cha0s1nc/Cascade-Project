// Search, Radio, Rediscover, and the video grids (Movies, TV Shows) with
// their pages.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/browse.dart' show parseCollapsedLibs;
import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/rediscover.dart';
import 'package:cascade/ui/metadata_editor.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/pages/detail.dart';
import 'package:cascade/ui/pages/downloads.dart' show VideoDownloadButton, FollowShowButton;
import 'package:cascade/ui/pages/home.dart';
import 'package:cascade/ui/pages/library.dart';
import 'package:cascade/ui/controls.dart' show PillTabs;
import 'package:cascade/ui/glass_button.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/widgets.dart';

// Search -----------------------------------------------------------------------

typedef _Results = ({List<Song> songs, List<Album> albums, List<Artist> artists, List<Video> movies, List<Video> shows});

/// Results for what is typed in the title bar, 250 ms after typing stops.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

/// The last searches, to run again with a click.
class _Recent extends StatelessWidget {
  const _Recent({required this.onPick});
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final s = PlayerScope.read(context).settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => s.recentSearches.isEmpty
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(child: SectionTitle('Recent searches', top: 0)),
                    TextButton(
                      onPressed: s.clearRecentSearches,
                      child: Text('Clear', style: ts(13, c: K.text2)),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final q in s.recentSearches) Pill(q, icon: Icons.history_rounded, primary: false, onTap: () => onPick(q))],
                ),
              ],
            ),
    );
  }
}

class _SearchPageState extends State<SearchPage> {
  Timer? _wait;
  String _query = '';
  Future<_Results>? _results;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final q = SearchScope.of(context).text.trim();
    if (q == _query) return;
    _query = q;
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      final s = PlayerScope.read(context).settings;
      final r = q.isEmpty ? null : LibraryScope.read(context).search(q);
      // Kept as a recent search once it finds something.
      r?.then((x) {
        if (x.songs.isNotEmpty || x.albums.isNotEmpty || x.artists.isNotEmpty || x.movies.isNotEmpty || x.shows.isNotEmpty) s.addRecentSearch(q);
      }).ignore();
      // A block body: an arrow would hand setState the Future, which it refuses.
      setState(() {
        _results = r;
      });
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageScroll(
    slivers: [
      SliverToBoxAdapter(
        child: PageHeader('Search', voice: _query.isEmpty ? 'Type in the bar above. Songs, albums, artists, movies and shows.' : 'Results for "$_query"'),
      ),
      if (_query.isEmpty) SliverToBoxAdapter(child: _Recent(onPick: (q) => SearchScope.of(context).text = q)),
      if (_results != null)
        Loading<_Results>(
          future: _results!,
          builder: (context, r) {
            if (r.songs.isEmpty && r.albums.isEmpty && r.artists.isEmpty && r.movies.isEmpty && r.shows.isEmpty) {
              return SliverToBoxAdapter(child: Empty('No results for "$_query".', icon: Icons.search_off_rounded));
            }
            return SliverMainAxisGroup(
              slivers: [
                if (r.songs.isNotEmpty) ...[
                  const SliverToBoxAdapter(child: SectionTitle('Songs', top: 0)),
                  SliverList.builder(
                    itemCount: r.songs.length,
                    itemBuilder: (c, i) => TrackRow(r.songs[i], index: i + 1, queue: [r.songs[i]], cols: TrackCols.playlist, showArt: true),
                  ),
                ],
                if (r.artists.isNotEmpty) ...[
                  const SliverToBoxAdapter(child: SectionTitle('Artists')),
                  CardGrid(count: r.artists.length, minWidth: 130, builder: (c, i) => artistCard(c, r.artists[i])),
                ],
                if (r.albums.isNotEmpty) ...[
                  const SliverToBoxAdapter(child: SectionTitle('Albums')),
                  CardGrid(count: r.albums.length, builder: (c, i) => albumCard(c, r.albums[i])),
                ],
                if (r.movies.isNotEmpty) ...[
                  const SliverToBoxAdapter(child: SectionTitle('Movies')),
                  CardGrid(count: r.movies.length, aspect: 2 / 3, minWidth: 140, builder: (c, i) => posterCard(c, r.movies[i])),
                ],
                if (r.shows.isNotEmpty) ...[
                  const SliverToBoxAdapter(child: SectionTitle('TV Shows')),
                  CardGrid(count: r.shows.length, aspect: 2 / 3, minWidth: 140, builder: (c, i) => posterCard(c, r.shows[i])),
                ],
              ],
            );
          },
        ),
    ],
  );
}

// Radio ------------------------------------------------------------------------

/// Radio: the server's Live TV channels, played as audio.
class RadioPage extends StatefulWidget {
  const RadioPage({super.key});

  @override
  State<RadioPage> createState() => _RadioPageState();
}

class _RadioPageState extends State<RadioPage> {
  late Future<List<Song>> _channels = LibraryScope.read(context).radioChannels();

  @override
  Widget build(BuildContext context) => PageScroll(
    slivers: [
      const SliverToBoxAdapter(child: PageHeader('Radio', voice: 'Live channels from your server.')),
      Loading<List<Song>>(
        future: _channels,
        onRetry: () => setState(() => _channels = LibraryScope.read(context).radioChannels()),
        builder: (context, channels) => channels.isEmpty
            ? const SliverToBoxAdapter(child: Empty('No channels on your server.', icon: Icons.radio_outlined))
            : CardGrid(
                count: channels.length,
                builder: (c, i) => MediaCard(
                  title: channels[i].title,
                  subtitle: channels[i].artist,
                  art: channels[i].art,
                  image: channels[i].image,
                  onTap: () => PlayerScope.read(c).play(channels[i], channels, 'Radio'),
                ),
              ),
      ),
    ],
  );
}

// Rediscover -------------------------------------------------------------------

class RediscoverPage extends StatefulWidget {
  const RediscoverPage({super.key});

  @override
  State<RediscoverPage> createState() => _RediscoverPageState();
}

class _RediscoverPageState extends State<RediscoverPage> {
  late final Future<Shelves> _shelves = () async {
    final lib = LibraryScope.read(context);
    final [albums, songs] = await Future.wait([lib.albumItems(), lib.songItems()]);
    return rediscover(albums, songs, DateTime.now());
  }();

  /// The Rediscover mix: songs from all three shelves, shuffled.
  Future<void> _mix(Shelves s) async {
    final lib = LibraryScope.read(context);
    final j = lib.jf;
    if (j == null) return;
    final albums = [...s.usedToLove.take(8), ...s.neverPlayed.take(8), ...s.forgotten.where((i) => i['Type'] == 'MusicAlbum').take(6)];
    final songs = [
      for (final a in albums) ...(await lib.tracksOf(j.album(a))).take(3),
      for (final i in s.forgotten.where((i) => i['Type'] == 'Audio').take(12)) j.song(i),
    ];
    if (mounted) await playAll(PlayerScope.read(context), songs, 'Rediscover mix', shuffle: true);
  }

  @override
  Widget build(BuildContext context) {
    final j = LibraryScope.of(context).jf;
    return PageScroll(
      slivers: [
        Loading<Shelves>(
          future: _shelves,
          builder: (context, s) {
            Widget shelf(String title, String why, List<Item> items) => SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(child: SectionTitle(title, link: why)),
                if (items.isEmpty)
                  SliverToBoxAdapter(
                    child: Text('Nothing here today.', style: ts(13, c: K.text3)),
                  )
                else
                  CardGrid(
                    count: items.length.clamp(0, 12),
                    builder: (c, i) {
                      final it = items[i];
                      if (it['Type'] == 'Audio') {
                        final song = j!.song(it);
                        return MediaCard(
                          title: song.title,
                          subtitle: song.artist,
                          art: song.art,
                          image: song.image,
                          onTap: () => PlayerScope.read(c).play(song, [song]),
                          onMenu: (o) => songMenu(c, song, o),
                        );
                      }
                      return albumCard(c, j!.album(it));
                    },
                  ),
              ],
            );
            return SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: PageHeader(
                    'Rediscover',
                    voice: 'Music you have and forgot about. New picks every day.',
                    actions: [Pill('Rediscover mix', icon: Icons.auto_awesome_rounded, onTap: () => _mix(s))],
                  ),
                ),
                shelf('Used to love', 'Played 20 times or more, not in a year', s.usedToLove),
                shelf('Never played', 'In your library six months or more', s.neverPlayed),
                shelf('Forgotten favorites', 'Liked, not played in six months', s.forgotten),
              ],
            );
          },
        ),
      ],
    );
  }
}

// Video ------------------------------------------------------------------------

Widget posterCard(BuildContext context, Video v) {
  final demo = LibraryScope.read(context).demo;
  return MediaCard(
    title: v.title,
    subtitle: v.episode,
    art: v.art,
    image: v.image,
    aspect: 2 / 3,
    onTap: () => openVideo(context, v),
    hoverPlay: demo ? null : (_playLabel(v), () => _playPoster(context, v)),
    onMenu: demo ? null : (at) => videoMenu(context, v, at),
  );
}

String _playLabel(Video v) => v.type == 'Series' ? 'Play next episode' : (v.progress > 0 ? 'Resume' : 'Play');

/// Plays a poster: a movie where it was left (the player resumes), a show
/// at its next episode. [fromStart] plays a movie from the beginning.
Future<void> _playPoster(BuildContext context, Video v, {bool fromStart = false}) async {
  final lib = LibraryScope.read(context);
  final j = lib.jf;
  if (j == null) return;
  Item? item;
  if (v.type == 'Series') {
    final res = await j.get('/Shows/NextUp', {'UserId': j.userId, 'SeriesId': v.id});
    item = ((res as Map)['Items'] as List).cast<Item>().firstOrNull;
    if (item == null && context.mounted) return toast(context, 'Nothing up next in ${v.title}.');
  } else {
    item = await lib.item(v.id);
    // The player looks the item up again, so say so rather than edit it.
    if (item != null && fromStart) item = {...item, fromStartKey: true};
  }
  if (item != null && context.mounted) playVideo(context, item);
}

/// A movie's or show's menu: the poster's More button and right click.
void videoMenu(BuildContext context, Video v, Offset at) {
  final lib = LibraryScope.read(context);
  final fav = lib.isFavorite(v.id, v.favorite);
  showItemMenu(context, at, disabled: editMetadataOff(lib), [
    (_playLabel(v), Icons.play_arrow_rounded, () => _playPoster(context, v)),
    if (v.type == 'Movie' && v.progress > 0) ('Play from the start', Icons.replay_rounded, () => _playPoster(context, v, fromStart: true)),
    null,
    (
      v.played ? 'Mark unplayed' : 'Mark played',
      v.played ? Icons.remove_done_rounded : Icons.done_all_rounded,
      () async {
        await lib.setPlayed(v.id, !v.played);
        if (context.mounted) toast(context, v.played ? 'Marked ${v.title} unplayed.' : 'Marked ${v.title} played.');
      },
    ),
    (fav ? 'Unlike' : 'Like', fav ? Icons.favorite_rounded : Icons.favorite_border_rounded, () => lib.toggleFavorite(v.id, v.favorite)),
    ('Go to details', Icons.info_outline_rounded, () => openVideo(context, v)),
    editMetadataEntry(context, v.id),
  ]);
}

/// Movies or TV Shows: the chosen libraries' posters, sorted by name. With
/// more than one library chosen, each gets its own section that folds away,
/// as on the desktop; which are folded is kept under its `collapsedLibs` key.
class VideoGridPage extends StatefulWidget {
  const VideoGridPage({super.key, required this.shows});
  final bool shows;

  @override
  State<VideoGridPage> createState() => _VideoGridPageState();
}

typedef _LibGroup = ({String? id, String name, List<Video> items});

class _VideoGridPageState extends State<VideoGridPage> {
  late final Future<List<_LibGroup>> _groups = _load();
  Set<String> _collapsed = {};

  Future<List<_LibGroup>> _load() async {
    final lib = LibraryScope.read(context);
    final j = lib.jf;
    _collapsed = await loadCollapsedLibs();
    if (j == null) return [(id: null, name: '', items: demoContinueWatching)];
    final ids = widget.shows ? lib.showIds : lib.movieIds;
    Future<List<Video>> fetch(List<String>? only) async => [
      for (final i in await j.getAllPaged('/Items', {
        'userId': j.userId,
        'IncludeItemTypes': widget.shows ? 'Series' : 'Movie',
        'Recursive': true,
        'SortBy': 'SortName',
        'Fields': 'ProductionYear,UserData,SortName,ChildCount,RunTimeTicks',
      }, only))
        poster(j, i),
    ];
    if (ids.length < 2) return [(id: null, name: '', items: await fetch(ids))];
    final libs = widget.shows ? lib.showLibs : lib.movieLibs;
    String name(String id) => libs.firstWhere((l) => l['Id'] == id, orElse: () => {'Name': 'Library'})['Name'] as String? ?? 'Library';
    final lists = await Future.wait([
      for (final id in ids) fetch([id]),
    ]);
    return [for (var k = 0; k < ids.length; k++) (id: ids[k], name: name(ids[k]), items: lists[k])];
  }

  void _toggle(String id) {
    setState(() => _collapsed.contains(id) ? _collapsed.remove(id) : _collapsed.add(id));
    saveCollapsedLibs(_collapsed);
  }

  Widget _grid(List<Video> items) => CardGrid(count: items.length, aspect: 2 / 3, minWidth: 150, builder: (c, i) => posterCard(c, items[i]));

  @override
  Widget build(BuildContext context) => PageScroll(
    slivers: [
      Loading<List<_LibGroup>>(
        future: _groups,
        builder: (context, groups) {
          final total = groups.fold(0, (n, g) => n + g.items.length);
          return SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: PageHeader(
                  widget.shows ? 'TV Shows' : 'Movies',
                  voice: '$total ${widget.shows ? (total == 1 ? 'show' : 'shows') : (total == 1 ? 'movie' : 'movies')}',
                ),
              ),
              if (total == 0)
                const SliverToBoxAdapter(child: Empty('Nothing in the chosen libraries.', icon: Icons.movie_outlined))
              else if (groups.length == 1)
                _grid(groups.single.items)
              else
                for (final g in groups) ...[
                  SliverToBoxAdapter(
                    child: _GroupHeader(name: g.name, count: g.items.length, open: !_collapsed.contains(g.id), onTap: () => _toggle(g.id!)),
                  ),
                  if (!_collapsed.contains(g.id)) _grid(g.items),
                ],
            ],
          );
        },
      ),
    ],
  );
}

Future<Set<String>> loadCollapsedLibs() async => parseCollapsedLibs((await SharedPreferences.getInstance()).getString('collapsedLibs'));

Future<void> saveCollapsedLibs(Set<String> ids) async => (await SharedPreferences.getInstance()).setString('collapsedLibs', jsonEncode([...ids]));

/// A library section's header in a grouped poster grid: its name and count,
/// and a chevron that folds it.
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.name, required this.count, required this.open, required this.onTap});
  final String name;
  final int count;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    expanded: open,
    child: Hover(
      onTap: onTap,
      label: '$name, $count',
      builder: (_, on) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 10),
        child: Row(
          children: [
            AnimatedRotation(
              turns: open ? 0 : -0.25,
              duration: Motion.fast,
              child: Icon(Icons.expand_more_rounded, size: 20, color: on ? K.text : K.text2),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(name, style: Txt.section(), overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: 10),
            Text('$count', style: ts(13, c: K.text3)),
          ],
        ),
      ),
    ),
  );
}

/// A movie or series as a poster card (the Primary image, not the backdrop).
Video poster(Jellyfin j, Item i) {
  final id = i['Id'] as String;
  final year = i['ProductionYear'];
  final user = i['UserData'] as Map?;
  final at = (user?['PlaybackPositionTicks'] as num? ?? 0).toDouble(), length = (i['RunTimeTicks'] as num? ?? 0).toDouble();
  return Video(
    i['Name'] as String? ?? '',
    i['Type'] == 'Series' ? '${year ?? ''}${i['ChildCount'] != null ? ' · ${i['ChildCount']} seasons' : ''}' : '${year ?? ''}',
    '',
    length > 0 ? (at / length).clamp(0, 1) : 0,
    artFor(id),
    id: id,
    type: i['Type'] as String? ?? '',
    image: j.image(id, (i['ImageTags'] as Map?)?['Primary'] as String?, width: 400),
    played: user?['Played'] == true,
    favorite: user?['IsFavorite'] == true,
  );
}

/// A movie's or series' page: backdrop, overview, and for a series its
/// seasons and episodes. Playing them comes with the video player.
class VideoPage extends StatefulWidget {
  const VideoPage(this.id, {super.key});
  final String id;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  late final Future<(Item, List<Item>)> _data = () async {
    final lib = LibraryScope.read(context);
    final j = lib.jf;
    final item = await lib.item(widget.id);
    if (j == null || item == null) throw JellyfinError('This is gone from the server.');
    if (item['Type'] != 'Series') return (item, <Item>[]);
    final eps = await j.get('/Shows/${widget.id}/Episodes', {'userId': j.userId, 'Fields': 'Overview,UserData'});
    return (item, ((eps as Map)['Items'] as List).cast<Item>());
  }();

  /// The season shown (null: the first with an episode left to watch).
  int? _season;

  /// Episodes as stills in a grid rather than rows, for every show (a
  /// Flutter-only key: the desktop app has no episode grid).
  bool _grid = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) => mounted && p.getString('episodeView') == 'grid' ? setState(() => _grid = true) : null);
  }

  void _setGrid(bool grid) {
    setState(() => _grid = grid);
    SharedPreferences.getInstance().then((p) => p.setString('episodeView', grid ? 'grid' : 'list'));
  }

  @override
  Widget build(BuildContext context) => Loading<(Item, List<Item>)>(
    future: _data,
    sliver: false,
    builder: (context, d) {
      final (item, episodes) = d;
      final j = LibraryScope.read(context).jf!;
      final canEdit = editMetadataBlocked(LibraryScope.of(context)) == null;
      final v = poster(j, item);
      final (:bySeason, :seasons, :first) = seasonsOf(episodes);
      final season = bySeason.containsKey(_season) ? _season! : first;
      final eps = bySeason[season] ?? const <Item>[];
      String? still(Item e) => j.image(e['Id'] as String?, (e['ImageTags'] as Map?)?['Primary'] as String?, width: 400);
      double resumed(Item e) {
        final at = ((e['UserData'] as Map?)?['PlaybackPositionTicks'] as num? ?? 0).toDouble(), length = (e['RunTimeTicks'] as num? ?? 0).toDouble();
        return length > 0 ? (at / length).clamp(0, 1) : 0;
      }

      String title(Item e) => e['IndexNumber'] != null ? '${e['IndexNumber']}. ${e['Name'] ?? ''}' : e['Name'] as String? ?? '';
      String minutes(Item e) => e['RunTimeTicks'] != null ? '${((e['RunTimeTicks'] as num) / 6e8).round()} min' : '';
      return PageScroll(
        slivers: [
          SliverToBoxAdapter(
            child: DetailHeader(
              label: item['Type'] == 'Series' ? 'TV Show' : 'Movie',
              title: v.title,
              art: v.art,
              image: v.image,
              aspect: 2 / 3,
              meta: [
                if (item['ProductionYear'] != null) '${item['ProductionYear']}',
                if (item['OfficialRating'] != null) item['OfficialRating'] as String,
                if (item['RunTimeTicks'] != null && item['Type'] != 'Series') '${((item['RunTimeTicks'] as num) / 6e8).round()} min',
              ].join(' · '),
              voice: (item['Taglines'] as List?)?.firstOrNull as String?,
              actions: [
                playVideoButton(context, item),
                likeBtn(context, v.id, (item['UserData'] as Map?)?['IsFavorite'] == true),
                VideoDownloadButton(item),
                if (item['Type'] == 'Series') FollowShowButton(item['Id'] as String),
                if (canEdit) GlassBtn(Icons.edit_outlined, editMetadataLabel, () => openMetadataEditor(context, v.id)),
              ],
            ),
          ),
          if ((item['Overview'] as String? ?? '').isNotEmpty)
            SliverToBoxAdapter(
              child: Text(item['Overview'] as String, style: ts(14, c: K.text2, h: 1.55)),
            ),
          if (episodes.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: SectionTitle(
                seasons.length == 1 ? (season == 0 ? 'Specials' : 'Episodes') : 'Episodes',
                link: _grid ? 'List' : 'Grid',
                onLink: () => _setGrid(!_grid),
              ),
            ),
            // One season at a time, as the desktop's season tabs.
            if (seasons.length > 1)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      Flexible(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: PillTabs(
                            small: true,
                            tabs: [for (final n in seasons) ('$n', n == 0 ? 'Specials' : 'Season $n', null)],
                            value: '$season',
                            onChanged: (n) => setState(() => _season = int.parse(n)),
                          ),
                        ),
                      ),
                      // The season shown, as one download.
                      if (seasonItem(item, eps) case final s?) ...[
                        const SizedBox(width: 8),
                        VideoDownloadButton(s, small: true),
                        if (canEdit)
                          IconBtn(Icons.edit_outlined, 'Edit this season\'s metadata', () => openMetadataEditor(context, s['Id'] as String), size: 16),
                      ],
                    ],
                  ),
                ),
              ),
            if (_grid)
              CardGrid(
                count: eps.length,
                minWidth: 220,
                aspect: 16 / 9,
                builder: (c, i) {
                  final e = eps[i];
                  return MediaCard(
                    title: title(e),
                    subtitle: [if (!_unwatched(e)) 'Watched', if (minutes(e).isNotEmpty) minutes(e)].join(' · '),
                    art: artFor(e['Id'] as String? ?? ''),
                    image: still(e),
                    aspect: 16 / 9,
                    onTap: () => playVideo(c, e),
                  );
                },
              )
            else
              SliverList.builder(
                itemCount: eps.length,
                itemBuilder: (c, i) {
                  final e = eps[i];
                  final at = resumed(e);
                  final width = narrow(c) ? 112.0 : 160.0;
                  return Hover(
                    onTap: () => playVideo(c, e),
                    builder: (_, on) => Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: on ? K.line : Colors.transparent, borderRadius: BorderRadius.circular(10)),
                      child: Row(
                        children: [
                          SizedBox(
                            width: width,
                            height: width * 9 / 16,
                            child: Stack(
                              children: [
                                Positioned.fill(child: Cover(artFor(e['Id'] as String? ?? ''), image: still(e), radius: 8)),
                                // Where it was left, as on the movie posters.
                                if (at > 0 && _unwatched(e))
                                  Positioned(
                                    left: 6,
                                    right: 6,
                                    bottom: 6,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(2),
                                      child: LinearProgressIndicator(value: at, minHeight: 3, color: K.accent, backgroundColor: const Color(0x66000000)),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(title(e), style: ts(14, w: FontWeight.w500)),
                                if ((e['Overview'] as String? ?? '').isNotEmpty)
                                  Text(
                                    e['Overview'] as String,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: ts(12, c: K.text3, h: 1.4),
                                  ),
                                if (minutes(e).isNotEmpty) Text(minutes(e), style: ts(12, c: K.text3)),
                              ],
                            ),
                          ),
                          if (!_unwatched(e)) Icon(Icons.check_circle_rounded, size: 16, color: K.accent),
                          VideoDownloadButton(e, small: true),
                          if (canEdit) IconBtn(Icons.edit_outlined, 'Edit this episode\'s metadata', () => openMetadataEditor(c, e['Id'] as String), size: 16),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ],
      );
    },
  );
}

bool _unwatched(Item e) => (e['UserData'] as Map?)?['Played'] != true;

/// A season as an item to download, made from its episodes' own fields
/// (the page lists episodes, not seasons); null without a season id.
Item? seasonItem(Item series, List<Item> episodes) {
  final e = episodes.firstOrNull;
  final id = e?['SeasonId'];
  if (e == null || id is! String) return null;
  final n = e['ParentIndexNumber'] as int?;
  return {
    'Id': id,
    'Name': e['SeasonName'] ?? (n == 0 ? 'Specials' : 'Season ${n ?? ''}'),
    'Type': 'Season',
    'SeriesId': series['Id'],
    'SeriesName': series['Name'],
    'IndexNumber': ?n,
  };
}

/// A show's episodes by season, the seasons in order with Specials (0) last,
/// and the one to open on: the first with an episode left to watch, else the
/// first.
({Map<int, List<Item>> bySeason, List<int> seasons, int first}) seasonsOf(List<Item> episodes) {
  final bySeason = <int, List<Item>>{};
  for (final e in episodes) {
    bySeason.putIfAbsent(e['ParentIndexNumber'] as int? ?? 0, () => []).add(e);
  }
  final seasons = bySeason.keys.toList()..sort((a, b) => a == 0 ? 1 : (b == 0 ? -1 : a - b));
  final first = seasons.firstWhere((n) => n != 0 && bySeason[n]!.any(_unwatched), orElse: () => seasons.firstOrNull ?? 0);
  return (bySeason: bySeason, seasons: seasons, first: first);
}

/// Marks an item to play from the beginning, ignoring where it was left.
const fromStartKey = 'CascadeFromStart';

/// Set by the video player (phase 5); until then videos say so.
void Function(BuildContext context, Item item)? videoPlayer;

void playVideo(BuildContext context, Item item) {
  final play = videoPlayer;
  if (play == null) return toast(context, 'Video playback is not built yet.');
  play(context, item);
}

Widget playVideoButton(BuildContext context, Item item) =>
    GlassBtn(Icons.play_arrow_rounded, item['Type'] == 'Series' ? 'Play next episode' : 'Play', primary: true, () async {
      if (item['Type'] != 'Series') return playVideo(context, item);
      final lib = LibraryScope.read(context);
      final res = await lib.jf!.get('/Shows/NextUp', {'UserId': lib.jf!.userId, 'SeriesId': item['Id']});
      final next = ((res as Map)['Items'] as List).cast<Item>().firstOrNull;
      if (context.mounted && next != null) playVideo(context, next);
    });
