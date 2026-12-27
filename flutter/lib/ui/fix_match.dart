import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/lyric_match.dart';
import 'package:cascade/core/lyric_sources.dart' show lookupArtist;
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/spicy_lyrics.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/widgets.dart';

/// "Fix the match": pick the right lyrics for this song from every source at
/// once, best first (core/lyric_match.dart), and nudge their timing. Kept per
/// account (core/spicy_lyrics.dart SpicyOverride). Sits over the lyrics rather
/// than in a dialog, so a pick or a nudge shows on them live. Sources that are
/// off are not asked, nor is anything but the server with "Only from your
/// server" on. A pasted Spotify link picks that track's SpicyLyrics.
class FixMatch extends StatefulWidget {
  const FixMatch({super.key, required this.song, required this.settings, required this.onClose, this.tall = false});
  final Song song;
  final Settings settings;
  final VoidCallback onClose;

  /// In the drawer over the art: the results take the height.
  final bool tall;

  @override
  State<FixMatch> createState() => _FixMatchState();
}

class _FixMatchState extends State<FixMatch> {
  late final _query = TextEditingController(text: '${widget.song.title} ${widget.song.searchArtist}'.trim());
  final _focus = FocusNode();
  StreamSubscription<SourceFound>? _search;
  String? _typed, _message;
  final _found = <LyricMatch>[], _failed = <String>[];
  bool _busy = false;

  SpicyOverride? get _fix => widget.settings.spicyOverrides[widget.song.id];

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _look();
    });
  }

  @override
  void dispose() {
    _search?.cancel();
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// By the song's own tags, or by what was [typed].
  void _look({String? typed}) {
    final f = LibraryScope.read(context).lyrics;
    if (f == null) return;
    _search?.cancel();
    setState(() {
      _typed = typed;
      _message = null;
      _found.clear();
      _failed.clear();
      _busy = true;
    });
    _search = f
        .findMatches(widget.song, typed: typed)
        .listen(
          (r) => setState(() {
            _found.addAll(r.found);
            if (r.failed) _failed.add(r.source);
          }),
          onDone: () => setState(() => _busy = false),
        );
  }

  void _submit(String text) {
    final id = parseSpotifyTrackId(text);
    if (id != null) return _pick((source: 'SpicyLyrics', id: id));
    if (text.contains('spotify.com')) return setState(() => _message = 'That is not a Spotify song link. Copy one from Share, Copy Song Link.');
    if (text.trim().isNotEmpty) _look(typed: text);
  }

  void _pick(LyricPick p) {
    final spicy = p.source == 'SpicyLyrics';
    widget.settings.setSpicyOverride(widget.song.id, spicyId: spicy ? p.id : null, pick: spicy ? null : p, offsetMs: _fix?.offsetMs ?? 0);
    setState(() {});
  }

  bool _picked(LyricMatch m) => m.pick.source == 'SpicyLyrics' ? _fix?.spicyId == m.pick.id : _fix?.pick == m.pick;

  void _nudge(int ms) {
    widget.settings.setSpicyOverride(widget.song.id, spicyId: _fix?.spicyId, pick: _fix?.pick, offsetMs: (_fix?.offsetMs ?? 0) + ms);
    setState(() {});
  }

  void _clear() {
    widget.settings.setSpicyOverride(widget.song.id);
    setState(() {});
  }

  String? get _note {
    if (_message case final m?) return m;
    if (_busy) return null;
    final down = _failed.isEmpty ? '' : 'Could not reach ${_failed.join(', ')}.';
    return _found.isEmpty ? 'Nothing found for that. $down'.trim() : (down.isEmpty ? null : down);
  }

  /// The results: the drawer's height, or up to 240 px over the lyrics.
  Widget _sized(Widget list) => widget.tall
      ? Expanded(
          child: Padding(padding: const EdgeInsets.only(top: 8), child: list),
        )
      : ConstrainedBox(constraints: const BoxConstraints(maxHeight: 240), child: list);

  @override
  Widget build(BuildContext context) {
    final s = widget.song, fix = _fix, ms = fix?.offsetMs ?? 0;
    final timing = ms == 0 ? 'On time' : '${(ms.abs() / 1000).toStringAsFixed(2)} s ${ms > 0 ? 'later' : 'earlier'}';
    final ranked = rankMatches(_found, LyricWanted(title: s.title, artist: lookupArtist(s.albumArtist, s.artist), seconds: s.seconds, typed: _typed));
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onClose},
      child: FocusTraversalGroup(
        child: Container(
          margin: widget.tall ? null : const EdgeInsets.only(bottom: 10),
          padding: EdgeInsets.all(widget.tall ? 18 : 12),
          decoration: BoxDecoration(
            color: K.surface.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(widget.tall ? 18 : 14),
            boxShadow: widget.tall ? const [BoxShadow(color: Color(0x59000000), blurRadius: 32, offset: Offset(0, 12))] : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Fix the match', style: ts(widget.tall ? 15 : 13, w: FontWeight.w600)),
                  ),
                  IconBtn(Icons.close_rounded, 'Close', widget.onClose, size: 16),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _query,
                focusNode: _focus,
                onSubmitted: _submit,
                style: ts(13),
                cursorColor: K.accent,
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: K.surface2,
                  labelText: 'Search every source or paste a Spotify link',
                  labelStyle: ts(12, c: K.text3),
                  suffixIcon: _busy
                      ? const Padding(
                          padding: EdgeInsets.all(10),
                          child: SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : null,
                ),
              ),
              if (_note case final m?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(m, style: ts(12, c: K.text2)),
                ),
              if (ranked.isEmpty && widget.tall)
                const Spacer()
              else if (ranked.isNotEmpty)
                _sized(
                  // Its own, so the rows' hover shows over the panel's color.
                  Material(
                    type: MaterialType.transparency,
                    child: ListView(shrinkWrap: !widget.tall, children: [for (final r in ranked) _row(r)]),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconBtn(Icons.remove_rounded, 'Lyrics 50 ms earlier', ms <= -maxSpicyOffsetMs ? null : () => _nudge(-50)),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        timing,
                        textAlign: TextAlign.center,
                        style: ts(12.5, c: K.text2),
                      ),
                    ),
                  ),
                  IconBtn(Icons.add_rounded, 'Lyrics 50 ms later', ms >= maxSpicyOffsetMs ? null : () => _nudge(50)),
                  const SizedBox(width: 8),
                  Pill('Clear', primary: false, onTap: fix == null ? null : _clear),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(RankedMatch r) {
    final m = r.match, on = _picked(m);
    return ListTile(
      key: ValueKey(m.pick),
      dense: true,
      selected: on,
      selectedColor: K.accent,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: on ? const Icon(Icons.check_rounded, size: 18) : const SizedBox(width: 18),
      minLeadingWidth: 18,
      title: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Text(
              '${m.title} · ${m.artist}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ts(13, c: on ? K.accent : (r.fits ? K.text : K.text2)),
            ),
          ),
          if (r.best)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: K.accent.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(99)),
              child: Text(
                'Best match',
                style: ts(11, w: FontWeight.w600, c: K.accent),
              ),
            ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 2),
          Text(
            [
              m.pick.source == 'Cascade' ? 'Your server' : m.pick.source,
              matchLength(m.seconds),
              switch (m.timing) {
                SheetTiming.words => 'Karaoke',
                SheetTiming.lines => 'Synced',
                SheetTiming.plain => 'Plain',
                SheetTiming.unknown => '',
              },
            ].where((x) => x.isNotEmpty).join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: ts(11.5, c: K.text2),
          ),
          Text(
            r.why,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: ts(11.5, c: K.text3),
          ),
        ],
      ),
      onTap: () => _pick(m.pick),
    );
  }
}
