// Compact mode's Library card: a search field, then what was played lately,
// favorites and playlists. Anything picked plays there and then; browsing any
// deeper is the full window's.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/widgets.dart';

typedef _Found = ({List<Song> songs, List<Album> albums, List<Album> playlists});

class CompactLibrary extends StatefulWidget {
  const CompactLibrary({super.key});

  @override
  State<CompactLibrary> createState() => _CompactLibraryState();
}

class _CompactLibraryState extends State<CompactLibrary> {
  final _query = TextEditingController(), _field = FocusNode();
  Timer? _wait;
  String _asked = '';
  _Found? _found;
  late final Future<List<Album>> _playlists = _loadPlaylists(LibraryScope.read(context));

  static Future<List<Album>> _loadPlaylists(Library lib) async {
    final j = lib.jf;
    return j == null ? lib.playlists : (await lib.playlistItems()).map(j.album).toList();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _query.dispose();
    _field.dispose();
    super.dispose();
  }

  void _typed(String text) {
    final q = text.trim();
    if (q == _asked) return;
    _wait?.cancel();
    setState(() {
      _asked = q;
      _found = null;
    });
    if (q.isEmpty) return;
    _wait = Timer(const Duration(milliseconds: 250), () async {
      final lib = LibraryScope.read(context);
      final r = await lib.search(q);
      final lists = await _playlists.catchError((_) => const <Album>[]);
      if (!mounted || _asked != q) return;
      final low = q.toLowerCase();
      setState(() => _found = (songs: r.songs, albums: r.albums, playlists: lists.where((a) => a.title.toLowerCase().contains(low)).take(5).toList()));
    });
  }

  void _clear() {
    _query.clear();
    _typed('');
  }

  Future<void> _play(String name, Future<List<Song>> Function() songs) async {
    final p = PlayerScope.read(context);
    try {
      final list = await songs();
      if (list.isNotEmpty) return await playAll(p, list, name);
      if (mounted) toast(context, 'Nothing to play in $name.');
    } catch (_) {
      if (mounted) toast(context, 'Could not load $name.');
    }
  }

  Future<List<Song>> _favorites() async {
    final lib = LibraryScope.read(context), j = lib.jf;
    if (j == null) return lib.recentlyPlayed;
    return [
      for (final i in await lib.songItems())
        if (lib.isFavorite(i['Id'] as String, (i['UserData'] as Map?)?['IsFavorite'] == true)) j.song(i),
    ];
  }

  Widget _row(String title, String? subtitle, Widget cover, VoidCallback onTap) => Hover(
    onTap: onTap,
    label: 'Play $title${subtitle == null ? '' : ', $subtitle'}',
    builder: (_, on) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      decoration: BoxDecoration(color: on ? K.line : null, borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          cover,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ts(13, w: FontWeight.w500),
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ts(11.5, c: K.text3),
                  ),
              ],
            ),
          ),
          if (on) Icon(Icons.play_arrow_rounded, size: 18, color: K.text2),
        ],
      ),
    ),
  );

  Widget _album(Album a, String kind) =>
      _row(a.title, kind, Cover(a.art, image: a.image, size: 34, radius: 6), () => _play(a.title, () => LibraryScope.read(context).tracksOf(a)));

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
    child: Text(
      text,
      style: ts(12, w: FontWeight.w600, c: K.text2),
    ),
  );

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.all(8),
    child: Text(text, style: ts(12.5, c: K.text2)),
  );

  List<Widget> _results() {
    final f = _found;
    if (f == null) return [_note('Searching…')];
    if (f.songs.isEmpty && f.albums.isEmpty && f.playlists.isEmpty) return [_note('No matches for "$_asked".')];
    return [
      for (final s in f.songs)
        _row(s.title, 'Song · ${s.artist}', Cover(s.art, image: s.image, size: 34, radius: 6), () => PlayerScope.read(context).play(s, [s])),
      for (final a in f.albums) _album(a, 'Album · ${a.artist}'),
      for (final a in f.playlists) _album(a, 'Playlist'),
    ];
  }

  List<Widget> _picks() {
    final recent = LibraryScope.of(context).recentlyPlayed.take(12).toList();
    return [
      if (recent.isNotEmpty) ...[
        _heading('Recently played'),
        SizedBox(
          height: 56,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: recent.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final s = recent[i];
              return Tooltip(
                message: '${s.title}, ${s.artist}',
                excludeFromSemantics: true,
                child: Hover(
                  onTap: () => PlayerScope.read(context).play(s, recent),
                  label: 'Play ${s.title}, ${s.artist}',
                  builder: (_, on) => Opacity(
                    opacity: on ? 0.8 : 1,
                    child: Cover(s.art, image: s.image, size: 56, radius: 8),
                  ),
                ),
              );
            },
          ),
        ),
      ],
      _heading('Playlists'),
      _row(
        'Favorites',
        null,
        SizedBox(width: 34, height: 34, child: Icon(Icons.favorite_rounded, size: 18, color: K.like)),
        () => _play('Favorites', _favorites),
      ),
      FutureBuilder(
        future: _playlists,
        builder: (context, r) =>
            r.hasError ? _note('Could not load your playlists.') : Column(children: [for (final a in r.data ?? const <Album>[]) _album(a, 'Playlist')]),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      CallbackShortcuts(
        // Escape empties the field, then lets go of it; the next one leaves
        // Compact mode.
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => _query.text.isEmpty ? _field.unfocus() : _clear()},
        child: SizedBox(
          height: 30,
          child: TextField(
            controller: _query,
            focusNode: _field,
            onChanged: _typed,
            style: ts(13),
            cursorColor: K.accent,
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: K.tint.withValues(alpha: 0.06),
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              prefixIcon: Icon(Icons.search_rounded, size: 15, color: K.text2),
              prefixIconConstraints: const BoxConstraints(minWidth: 30),
              hintText: 'Search your music',
              hintStyle: ts(12.5, c: K.text2),
              suffixIcon: _asked.isEmpty ? null : IconBtn(Icons.close_rounded, 'Clear the search', _clear, size: 14),
              suffixIconConstraints: const BoxConstraints(minHeight: 28),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: K.accent),
              ),
            ),
          ),
        ),
      ),
      Expanded(
        child: ListView(padding: const EdgeInsets.only(top: 4, bottom: 8), children: _asked.isEmpty ? _picks() : _results()),
      ),
    ],
  );
}
