// The metadata editor: the fields Jellyfin's own editor has for a song,
// album, artist, movie, show, season or episode, for administrators. The
// rules are core/metadata_edit.dart's; nothing is sent until Save, and Save
// only says so once the server's own copy has the change.
import 'package:flutter/material.dart';

import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/core/log.dart';
import 'package:cascade/core/metadata_edit.dart';
import 'package:cascade/ui/controls.dart';
import 'package:cascade/ui/media_info.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/widgets.dart';

const editMetadataLabel = 'Edit metadata';

/// Why Edit metadata is greyed out, or null when it can be used.
String? editMetadataBlocked(Library lib) => lib.local != null
    ? 'Your own folders are never changed'
    : lib.offline
    ? 'Needs your server'
    : (lib.isAdmin ? null : needsAdmin);

/// The menu entry, and [editMetadataOff] for showItemMenu's greyed ones
/// (Refresh metadata has the same limits).
(String, IconData, VoidCallback) editMetadataEntry(BuildContext context, String id) =>
    (editMetadataLabel, Icons.edit_outlined, () => openMetadataEditor(context, id));
Map<String, String> editMetadataOff(Library lib) => {editMetadataLabel: ?editMetadataBlocked(lib), refreshMetadataLabel: ?editMetadataBlocked(lib)};

Future<void> openMetadataEditor(BuildContext context, String id) =>
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => MetadataEditor(id));

class MetadataEditor extends StatefulWidget {
  const MetadataEditor(this.id, {super.key});
  final String id;

  @override
  State<MetadataEditor> createState() => _MetadataEditorState();
}

class _MetadataEditorState extends State<MetadataEditor> {
  Item? _item;
  Map _info = const {};
  int _major = 0;
  final _edits = <String, Object?>{};

  /// Fields holding something that is no number or date, and why.
  final _bad = <String, String>{};
  String? _error;
  bool _saving = false;

  /// Bumped to build the fields again from [_item].
  int _round = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    final lib = LibraryScope.read(context), j = lib.jf;
    if (j == null) return;
    try {
      final [item, info, server] = await Future.wait<Object?>([
        lib.item(widget.id),
        // Only for the choices; the rest can be edited without them.
        j
            .get('/Items/${widget.id}/MetadataEditor')
            .then(
              (r) => r as Object?,
              onError: (Object e) {
                log('metadata choices: $e');
                return null;
              },
            ),
        j.get('/System/Info/Public').then((r) => r as Object?, onError: (_) => null),
      ]);
      if (item == null) throw JellyfinError('This is gone from the server.');
      if (!mounted) return;
      setState(() {
        _item = item as Item;
        _info = info is Map ? info : const {};
        _major = server is Map ? int.tryParse('${server['Version']}'.split('.').first) ?? 0 : 0;
        _round++;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load this: $e');
    }
  }

  Object? _now(String key) => _edits.containsKey(key) ? _edits[key] : _item![key];

  void _set(String key, Object? value) => setState(() {
    _bad.remove(key);
    if (sameField(key, value, _item![key])) {
      _edits.remove(key);
    } else {
      _edits[key] = value;
    }
  });

  List<String> get _locked => (_now('LockedFields') as List? ?? const []).whereType<String>().toList();
  void _lock(String name, bool on) => _set('LockedFields', on ? [..._locked, name] : _locked.where((x) => x != name).toList());

  bool get _dirty => _edits.isNotEmpty || _bad.isNotEmpty;

  Future<void> _close() async {
    if (_saving) return;
    if (_dirty && !await confirm(context, 'Discard your changes?', 'They have not been saved.', 'Discard')) return;
    if (mounted) Navigator.of(context).pop();
  }

  String _labels(Iterable<String> keys) => [
    for (final k in keys) k == 'LockData' || k == 'LockedFields' ? 'Locks' : fieldsFor(_item!, _major).where((f) => f.key == k).firstOrNull?.label ?? k,
  ].join(', ');

  Future<void> _save() async {
    if (_saving || !_dirty) return;
    final lib = LibraryScope.read(context), player = PlayerScope.read(context), j = lib.jf;
    final blocked = editMetadataBlocked(lib);
    if (j == null || blocked != null) return setState(() => _error = blocked ?? 'Needs your server');
    if (_bad.isNotEmpty) return setState(() => _error = _bad.values.first);
    if ('${_now('Name') ?? ''}'.trim().isEmpty) return setState(() => _error = 'The title cannot be empty.');
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final fresh = await lib.item(widget.id);
      if (fresh == null) throw JellyfinError('This is gone from the server.');
      if (!mounted) return;
      final theirs = conflicts(_item!, fresh, _edits);
      if (theirs.isNotEmpty &&
          !await confirm(
            context,
            'Changed elsewhere meanwhile',
            'Someone else changed this since you opened it: ${_labels(theirs)}. Save yours over it, or cancel to see theirs.',
            'Save mine',
          )) {
        theirs.forEach(_edits.remove);
        _item = fresh;
        _round++;
        return;
      }
      if (!mounted) return;
      final also = alsoChanges(fresh, _edits);
      if (also.isNotEmpty && !await confirm(context, 'This changes more than one item', also.join('\n\n'), 'Save')) return;
      await j.post('/Items/${widget.id}', editedItem(fresh, _edits));
      final after = await lib.item(widget.id);
      if (after == null) throw JellyfinError('Saved, but the server no longer has it.');
      final lost = notKept(after, _edits);
      lib.itemEdited(after);
      if (after['Type'] == 'Audio') player.updateSong(widget.id, (old) => j.song({...after, 'PlaylistItemId': old.playlistItemId}));
      if (!mounted) return;
      if (lost.isEmpty) {
        toast(context, 'Saved ${after['Name'] ?? ''}');
        Navigator.of(context).pop();
        return;
      }
      _error = 'The server took the save but did not keep: ${_labels(lost)}.';
      _item = after;
      _edits.clear();
      _round++;
    } catch (e) {
      log('metadata save: $e');
      _error = 'Could not save: $e';
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final small = narrow(context), item = _item;
    final body = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(editMetadataLabel, style: Txt.section()),
                    if (item != null)
                      Text(
                        '${spaced('${item['Type']}'.replaceAll('Audio', 'Song').replaceAll('Music', ''))} · ${item['Name'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ts(13, c: K.text2),
                      ),
                  ],
                ),
              ),
              IconBtn(Icons.close_rounded, 'Close', _close),
            ],
          ),
        ),
        Expanded(
          child: item == null
              ? Center(
                  child: _error == null
                      ? const CircularProgressIndicator()
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!, style: ts(13, c: K.error)),
                            const SizedBox(height: 12),
                            Pill('Try again', onTap: _load, primary: false),
                          ],
                        ),
                )
              : SingleChildScrollView(key: ValueKey(_round), padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: _form(item)),
        ),
        if (item != null)
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: K.line)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(_error ?? '', style: ts(12, c: K.error)),
                  ),
                ),
                const SizedBox(width: 12),
                Pill('Cancel', primary: false, onTap: _saving ? null : _close),
                const SizedBox(width: 8),
                Pill(_saving ? 'Saving' : 'Save', onTap: _saving || !_dirty ? null : _save),
              ],
            ),
          ),
      ],
    );
    return PopScope(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (popped, _) => popped ? null : _close(),
      child: small
          ? Dialog.fullscreen(
              backgroundColor: K.panel,
              child: SafeArea(child: body),
            )
          : Dialog(
              backgroundColor: K.panel,
              insetPadding: const EdgeInsets.all(32),
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760, maxHeight: 820), child: body),
            ),
    );
  }

  Widget _form(Item item) {
    final fields = fieldsFor(item, _major), path = item['Path'];
    final locked = _now('LockData') == true;
    return LayoutBuilder(
      builder: (context, box) {
        // Two short fields to a line where there is room.
        final half = box.maxWidth < 520 ? box.maxWidth : (box.maxWidth - 16) / 2;
        const wide = {FieldKind.long, FieldKind.names, FieldKind.objects, FieldKind.days, FieldKind.people, FieldKind.ids, FieldKind.first};
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsGroup('Locks', [
              ToggleRow('Lock this item', locked, (on) => _set('LockData', on), subtitle: 'Refreshing metadata on the server then leaves all of it alone'),
              if (!locked)
                ToggleRow(
                  'Lock production locations',
                  _locked.contains('ProductionLocations'),
                  (on) => _lock('ProductionLocations', on),
                  subtitle: 'The other fields that can be locked have a lock beside them',
                ),
            ]),
            for (final group in {for (final f in fields) f.group}) ...[
              Padding(
                padding: const EdgeInsets.only(top: 22, bottom: 10),
                child: Semantics(header: true, child: Text(group.toUpperCase(), style: Txt.caps())),
              ),
              Wrap(
                spacing: 16,
                runSpacing: 14,
                children: [
                  for (final f in fields)
                    if (f.group == group) SizedBox(width: wide.contains(f.kind) ? box.maxWidth : half, child: _field(f, locked)),
                ],
              ),
            ],
            if (path is String && path.isNotEmpty) ...[
              const SizedBox(height: 22),
              Text('FILE', style: Txt.caps()),
              const SizedBox(height: 6),
              SelectableText(path, style: ts(12, c: K.text2)),
            ],
          ],
        );
      },
    );
  }

  Widget _field(MetaField f, bool allLocked) {
    final held = f.lock != null && _locked.contains(f.lock);
    final edited = _edits.containsKey(f.key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                f.label,
                style: ts(12, w: FontWeight.w500, c: edited ? K.accent : K.text2),
              ),
            ),
            if (f.lock != null && !allLocked)
              IconBtn(
                held ? Icons.lock_rounded : Icons.lock_open_rounded,
                held ? 'Unlock ${f.label.toLowerCase()}' : 'Lock ${f.label.toLowerCase()}, so a refresh leaves it alone',
                () => _lock(f.lock!, !held),
                size: 15,
                color: held ? K.accent : K.text3,
              ),
          ],
        ),
        const SizedBox(height: 4),
        _input(f),
        if (_bad[f.key] case final why?) Text(why, style: ts(12, c: K.error)),
        if (edited && f.lock != null && !held && !allLocked)
          TextButton(
            onPressed: () => _lock(f.lock!, true),
            style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 28), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            child: Text('The next refresh may undo this. Lock it?', style: ts(12, c: K.accent)),
          ),
      ],
    );
  }

  Widget _input(MetaField f) {
    final value = _now(f.key);
    Widget typed(String start, void Function(String) changed, {TextInputType? keys, String? hint, int lines = 1}) =>
        _Input(f.label, start, changed, keys: keys, hint: hint, lines: lines);

    void number(String s, num? Function(String) parse, Object? Function(num) store, String why) {
      if (s.trim().isEmpty) return _set(f.key, null);
      final n = parse(s.trim().replaceAll(',', '.'));
      if (n == null || n < 0) return setState(() => _bad[f.key] = why);
      _set(f.key, store(n));
    }

    switch (f.kind) {
      case FieldKind.text:
        return typed('${value ?? ''}', (s) => _set(f.key, s.trim().isEmpty ? null : s.trim()));
      case FieldKind.long:
        return typed('${value ?? ''}', (s) => _set(f.key, s.trim().isEmpty ? null : s), lines: 5);
      case FieldKind.first:
        return typed('${(value as List?)?.firstOrNull ?? ''}', (s) => _set(f.key, s.trim().isEmpty ? <String>[] : [s.trim()]));
      case FieldKind.integer:
        return typed('${value ?? ''}', (s) => number(s, int.tryParse, (n) => n, '${f.label} needs a whole number.'), keys: TextInputType.number);
      case FieldKind.number:
        return typed(
          '${value ?? ''}',
          (s) => number(s, double.tryParse, (n) => n, '${f.label} needs a number.'),
          keys: const TextInputType.numberWithOptions(decimal: true),
          hint: f.key == 'CriticRating' ? '0 to 100' : '0 to 10',
        );
      case FieldKind.minutes:
        return typed(
          value is num ? '${(value / 6e8).round()}' : '',
          (s) => number(s, int.tryParse, (n) => (n * 6e8).round(), 'The runtime needs a whole number of minutes.'),
          keys: TextInputType.number,
        );
      case FieldKind.date:
        return typed(value is String && value.length >= 10 ? value.substring(0, 10) : '', (s) {
          if (s.trim().isEmpty && f.key != 'DateCreated') return _set(f.key, null);
          final v = dateValue(s, _item![f.key]);
          v == null ? setState(() => _bad[f.key] = '${f.label} needs a date like 2024-05-31.') : _set(f.key, v);
        }, hint: 'YYYY-MM-DD');
      case FieldKind.choice:
        return Semantics(
          label: f.label,
          child: SelectBox<String>(
            value: value as String? ?? '',
            items: choicesFor(f.key, _info, value),
            onChanged: (v) => _set(f.key, v.isEmpty ? null : v),
            width: 220,
          ),
        );
      case FieldKind.names:
        return _Names(f.label, (value as List? ?? const []).whereType<String>().toList(), (v) => _set(f.key, v));
      case FieldKind.objects:
        final now = (value as List? ?? const []).whereType<Map>().toList();
        return _Names(f.label, [for (final o in now) '${o['Name']}'], (v) {
          // Ones already there go back as they came, id and all.
          _set(f.key, [
            for (final n in v) now.where((o) => o['Name'] == n).firstOrNull ?? {'Name': n},
          ]);
        });
      case FieldKind.days:
        final on = (value as List? ?? const []).whereType<String>().toSet();
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final d in weekdays)
              Chip_(
                d,
                on: on.contains(d),
                onTap: () => _set(f.key, [
                  for (final x in weekdays)
                    if (x == d ? !on.contains(x) : on.contains(x)) x,
                ]),
              ),
          ],
        );
      case FieldKind.people:
        return _People((value as List? ?? const []).whereType<Map>().toList(), (v) => _set(f.key, v));
      case FieldKind.ids:
        final ids = {...(value as Map? ?? const {})},
            names = {
              for (final e in (_info['ExternalIdInfos'] as List? ?? const []).whereType<Map>())
                if (e['Key'] is String) e['Key'] as String: '${e['Name']}',
            };
        return Column(
          children: [
            for (final k in {...names.keys, ...ids.keys.whereType<String>()})
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 150,
                      child: Text(names[k] ?? k, style: ts(12, c: K.text2)),
                    ),
                    Expanded(
                      child: _Input('${names[k] ?? k} id', '${ids[k] ?? ''}', (s) {
                        final next = {...(_now(f.key) as Map? ?? const {})};
                        s.trim().isEmpty ? next.remove(k) : next[k] = s.trim();
                        _set(f.key, next);
                      }),
                    ),
                  ],
                ),
              ),
          ],
        );
    }
  }
}

InputDecoration _box([String? hint]) => InputDecoration(
  hintText: hint,
  hintStyle: ts(13, c: K.text3),
  isDense: true,
  filled: true,
  fillColor: K.surface,
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: BorderSide(color: K.line),
  ),
);

/// A text box that keeps what is typed while the form around it redraws.
class _Input extends StatefulWidget {
  const _Input(this.label, this.start, this.changed, {this.keys, this.hint, this.lines = 1});
  final String label, start;
  final ValueChanged<String> changed;
  final TextInputType? keys;
  final String? hint;
  final int lines;

  @override
  State<_Input> createState() => _InputState();
}

class _InputState extends State<_Input> {
  late final _text = TextEditingController(text: widget.start);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    child: TextField(
      controller: _text,
      onChanged: widget.changed,
      keyboardType: widget.lines > 1 ? TextInputType.multiline : widget.keys,
      minLines: widget.lines > 1 ? 3 : 1,
      maxLines: widget.lines > 1 ? 10 : 1,
      style: ts(13),
      decoration: _box(widget.hint),
    ),
  );
}

/// A list of names, one entry at a time, so a comma in one stays in it.
class _Names extends StatefulWidget {
  const _Names(this.label, this.names, this.changed);
  final String label;
  final List<String> names;
  final ValueChanged<List<String>> changed;

  @override
  State<_Names> createState() => _NamesState();
}

class _NamesState extends State<_Names> {
  final _text = TextEditingController(), _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    // A name typed and left without Enter still counts.
    _focus.addListener(() => _focus.hasFocus ? null : _add());
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _add() {
    final n = _text.text.trim();
    if (n.isEmpty) return;
    _text.clear();
    if (!widget.names.any((x) => x.toLowerCase() == n.toLowerCase())) widget.changed([...widget.names, n]);
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      for (final (i, n) in widget.names.indexed)
        InputChip(
          label: Text(n, style: ts(12)),
          backgroundColor: K.surface,
          side: BorderSide(color: K.line),
          deleteIcon: Icon(Icons.close_rounded, size: 14, color: K.text3),
          deleteButtonTooltipMessage: 'Remove $n',
          onDeleted: () => widget.changed([...widget.names]..removeAt(i)),
        ),
      SizedBox(
        width: 200,
        child: Semantics(
          label: 'Add to ${widget.label.toLowerCase()}',
          child: TextField(
            controller: _text,
            focusNode: _focus,
            style: ts(13),
            decoration: _box('Add, then Enter'),
            onSubmitted: (_) {
              _add();
              _focus.requestFocus();
            },
          ),
        ),
      ),
    ],
  );
}

/// Cast and crew: a name, a job and, for a part, the role; in order.
class _People extends StatefulWidget {
  const _People(this.people, this.changed);
  final List<Map> people;
  final ValueChanged<List<Map>> changed;

  @override
  State<_People> createState() => _PeopleState();
}

class _PeopleState extends State<_People> {
  /// Each row keeps its key as rows move, so its boxes keep their text.
  late final _rows = [
    for (final p in widget.people) (UniqueKey(), {...p}),
  ];

  void _send() {
    setState(() {});
    widget.changed([
      for (final (_, p) in _rows)
        if ('${p['Name'] ?? ''}'.trim().isNotEmpty) p,
    ]);
  }

  void _move(int i, int by) {
    _rows.insert(i + by, _rows.removeAt(i));
    _send();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final (i, (key, p)) in _rows.indexed)
        Padding(
          key: key,
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: _Input('Name', '${p['Name'] ?? ''}', (s) {
                  // Another name is another person: the old one's id goes.
                  p
                    ..remove('Id')
                    ..['Name'] = s.trim();
                  _send();
                }, hint: 'Name'),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 3,
                child: _Input('Role', '${p['Role'] ?? ''}', (s) {
                  p['Role'] = s.trim();
                  _send();
                }, hint: 'Role'),
              ),
              const SizedBox(width: 6),
              SelectBox<String>(
                value: '${p['Type'] ?? 'Unknown'}',
                items: {
                  for (final t in {...personTypes, '${p['Type'] ?? 'Unknown'}'}) t: spaced(t),
                },
                onChanged: (t) {
                  p['Type'] = t;
                  _send();
                },
                width: 110,
              ),
              IconBtn(Icons.arrow_upward_rounded, 'Move up', i == 0 ? null : () => _move(i, -1), size: 15),
              IconBtn(Icons.arrow_downward_rounded, 'Move down', i == _rows.length - 1 ? null : () => _move(i, 1), size: 15),
              IconBtn(Icons.close_rounded, 'Remove ${p['Name'] ?? 'this person'}', () {
                _rows.removeAt(i);
                _send();
              }, size: 15),
            ],
          ),
        ),
      Pill(
        'Add a person',
        icon: Icons.add_rounded,
        primary: false,
        onTap: () => setState(() => _rows.add((UniqueKey(), {'Name': '', 'Role': '', 'Type': 'Actor'}))),
      ),
    ],
  );
}
