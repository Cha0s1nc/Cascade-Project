// Editing an item's metadata on the server: which fields each type has (the
// ones Jellyfin's own editor offers), and turning edits into the whole record
// the server wants back. POST /Items/{id} replaces every field, so what was
// not edited goes back exactly as it came. Pure; ui/metadata_editor.dart
// draws it.
import 'dart:convert';

import 'package:cascade/core/jellyfin.dart';

/// How a field is edited. The value is always the server's own shape.
enum FieldKind {
  text,
  long,
  number,
  integer,

  /// A date; its time of day, if any, is kept.
  date,

  /// One of the editor's choices for it (ratings, languages, a fixed list).
  choice,

  /// A list of plain strings, and one of `{Name}` objects.
  names,
  objects,

  /// Only the first of a list (the tagline).
  first,
  days,
  people,
  ids,
  minutes,
}

/// [lock] is the server's name for it among the fields that can be locked.
typedef MetaField = ({String key, String label, FieldKind kind, Set<String> types, String? lock, String group});

const editableTypes = {'Audio', 'MusicAlbum', 'MusicArtist', 'Movie', 'Series', 'Season', 'Episode'};
const _video = {'Movie', 'Series', 'Season', 'Episode'};
const _music = {'Audio', 'MusicAlbum'};

const List<MetaField> metadataFields = [
  (key: 'Name', label: 'Title', kind: FieldKind.text, types: editableTypes, lock: 'Name', group: 'Basics'),
  (key: 'OriginalTitle', label: 'Original title', kind: FieldKind.text, types: _video, lock: null, group: 'Basics'),
  (key: 'ForcedSortName', label: 'Sort title', kind: FieldKind.text, types: editableTypes, lock: null, group: 'Basics'),
  (key: 'ArtistItems', label: 'Artists', kind: FieldKind.objects, types: _music, lock: null, group: 'Basics'),
  (key: 'AlbumArtists', label: 'Album artists', kind: FieldKind.objects, types: _music, lock: null, group: 'Basics'),
  (key: 'Album', label: 'Album', kind: FieldKind.text, types: {'Audio'}, lock: null, group: 'Basics'),
  (key: 'IndexNumber', label: 'Track number', kind: FieldKind.integer, types: {'Audio'}, lock: null, group: 'Basics'),
  (key: 'ParentIndexNumber', label: 'Disc number', kind: FieldKind.integer, types: {'Audio'}, lock: null, group: 'Basics'),
  (key: 'ParentIndexNumber', label: 'Season number', kind: FieldKind.integer, types: {'Episode'}, lock: null, group: 'Basics'),
  (key: 'IndexNumber', label: 'Season number', kind: FieldKind.integer, types: {'Season'}, lock: null, group: 'Basics'),
  (key: 'IndexNumber', label: 'Episode number', kind: FieldKind.integer, types: {'Episode'}, lock: null, group: 'Basics'),
  (key: 'AirsBeforeSeasonNumber', label: 'Airs before season', kind: FieldKind.integer, types: {'Episode'}, lock: null, group: 'Basics'),
  (key: 'AirsAfterSeasonNumber', label: 'Airs after season', kind: FieldKind.integer, types: {'Episode'}, lock: null, group: 'Basics'),
  (key: 'AirsBeforeEpisodeNumber', label: 'Airs before episode', kind: FieldKind.integer, types: {'Episode'}, lock: null, group: 'Basics'),
  (key: 'Taglines', label: 'Tagline', kind: FieldKind.first, types: editableTypes, lock: null, group: 'Basics'),
  (key: 'Overview', label: 'Overview', kind: FieldKind.long, types: editableTypes, lock: 'Overview', group: 'Basics'),
  (key: 'ProductionYear', label: 'Year', kind: FieldKind.integer, types: editableTypes, lock: null, group: 'Dates'),
  (key: 'PremiereDate', label: 'Release date', kind: FieldKind.date, types: editableTypes, lock: null, group: 'Dates'),
  (key: 'EndDate', label: 'End date', kind: FieldKind.date, types: {'Series'}, lock: null, group: 'Dates'),
  (key: 'DateCreated', label: 'Date added', kind: FieldKind.date, types: editableTypes, lock: null, group: 'Dates'),
  (key: 'Status', label: 'Status', kind: FieldKind.choice, types: {'Series'}, lock: null, group: 'Dates'),
  (key: 'AirDays', label: 'Air days', kind: FieldKind.days, types: {'Series'}, lock: null, group: 'Dates'),
  (key: 'AirTime', label: 'Air time', kind: FieldKind.text, types: {'Series'}, lock: null, group: 'Dates'),
  (key: 'RunTimeTicks', label: 'Runtime in minutes', kind: FieldKind.minutes, types: {'Series'}, lock: 'Runtime', group: 'Dates'),
  (key: 'DisplayOrder', label: 'Episode order', kind: FieldKind.choice, types: {'Series'}, lock: null, group: 'Dates'),
  (key: 'CommunityRating', label: 'Community rating', kind: FieldKind.number, types: editableTypes, lock: null, group: 'Ratings'),
  (key: 'CriticRating', label: 'Critic rating', kind: FieldKind.number, types: {'Movie'}, lock: null, group: 'Ratings'),
  (key: 'OfficialRating', label: 'Parental rating', kind: FieldKind.choice, types: editableTypes, lock: 'OfficialRating', group: 'Ratings'),
  (key: 'CustomRating', label: 'Custom rating', kind: FieldKind.choice, types: editableTypes, lock: null, group: 'Ratings'),
  (key: 'Genres', label: 'Genres', kind: FieldKind.names, types: editableTypes, lock: 'Genres', group: 'Lists'),
  (key: 'Studios', label: 'Studios', kind: FieldKind.objects, types: editableTypes, lock: 'Studios', group: 'Lists'),
  (key: 'Tags', label: 'Tags', kind: FieldKind.names, types: editableTypes, lock: 'Tags', group: 'Lists'),
  (key: 'People', label: 'People', kind: FieldKind.people, types: editableTypes, lock: 'Cast', group: 'Lists'),
  (key: 'OriginalLanguage', label: 'Original language', kind: FieldKind.choice, types: {'Movie', 'Series', 'Episode'}, lock: null, group: 'More'),
  (key: 'AspectRatio', label: 'Original aspect ratio', kind: FieldKind.text, types: {'Movie', 'Episode'}, lock: null, group: 'More'),
  (key: 'Video3DFormat', label: '3D format', kind: FieldKind.choice, types: {'Movie', 'Episode'}, lock: null, group: 'More'),
  (key: 'PreferredMetadataLanguage', label: 'Metadata language', kind: FieldKind.choice, types: editableTypes, lock: null, group: 'More'),
  (key: 'PreferredMetadataCountryCode', label: 'Metadata country', kind: FieldKind.choice, types: editableTypes, lock: null, group: 'More'),
  (key: 'ProviderIds', label: 'External ids', kind: FieldKind.ids, types: editableTypes, lock: null, group: 'More'),
];

/// The jobs a person can have, as the server names them.
const personTypes = [
  'Actor', 'GuestStar', 'Director', 'Writer', 'Producer', 'Creator', 'Composer', 'Conductor', 'Lyricist', 'Arranger', 'Engineer', 'Mixer', 'Remixer', //
  'Artist', 'AlbumArtist', 'Author', 'Illustrator', 'Editor', 'Translator', 'Narrator', 'Unknown',
];
const weekdays = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

/// `GuestStar` as people read it.
String spaced(String name) => name.replaceAllMapped(RegExp(r'(?<=[a-z])[A-Z]'), (m) => ' ${m[0]!.toLowerCase()}');

/// The fields to show for [item]. [serverMajor] is the server's version, 0
/// when unknown: original language came with 12.
List<MetaField> fieldsFor(Item item, int serverMajor) => [
  for (final f in metadataFields)
    if (f.types.contains(item['Type']) &&
        (!f.key.startsWith('Airs') || item['ParentIndexNumber'] == 0) &&
        (f.key != 'OriginalLanguage' || serverMajor >= 12 || item['OriginalLanguage'] != null))
      f,
];

/// The choices for [key], value to label, '' being none. [info] is the
/// server's MetadataEditor answer. A current value that is not among them
/// (a newer server's, or free text) is kept as one.
Map<String, String> choicesFor(String key, Map info, Object? current) {
  List<Map> list(String k) => (info[k] as List? ?? const []).whereType<Map>().toList();
  Map<String, String> languages(String code) => {
    for (final c in list('Cultures'))
      if (c[code] is String && (c[code] as String).isNotEmpty) c[code] as String: '${c['DisplayName'] ?? c['Name'] ?? c[code]}',
  };
  final out = <String, String>{
    '': 'None',
    ...switch (key) {
      'OfficialRating' || 'CustomRating' => {
        for (final r in list('ParentalRatingOptions'))
          if (r['Name'] is String) r['Name'] as String: r['Name'] as String,
      },
      'OriginalLanguage' => languages('ThreeLetterISOLanguageName'),
      'PreferredMetadataLanguage' => languages('TwoLetterISOLanguageName'),
      'PreferredMetadataCountryCode' => {
        for (final c in list('Countries'))
          if (c['TwoLetterISORegionName'] is String) c['TwoLetterISORegionName'] as String: '${c['DisplayName'] ?? c['Name']}',
      },
      'Status' => const {'Continuing': 'Continuing', 'Ended': 'Ended', 'Unreleased': 'Not yet released'},
      'DisplayOrder' => const {
        'originalAirDate': 'Original air date',
        'absolute': 'Absolute',
        'dvd': 'DVD',
        'digital': 'Digital',
        'storyArc': 'Story arc',
        'production': 'Production',
        'tv': 'TV',
        'alternate': 'Alternate',
        'regional': 'Regional',
        'altdvd': 'Alternate DVD',
      },
      'Video3DFormat' => const {
        'HalfSideBySide': 'Half side by side',
        'FullSideBySide': 'Full side by side',
        'HalfTopAndBottom': 'Half top and bottom',
        'FullTopAndBottom': 'Full top and bottom',
        'MVC': 'MVC',
      },
      _ => const {},
    },
  };
  if (current is String && !out.containsKey(current)) out[current] = current;
  return out;
}

/// A date as typed (2024-05-09) in the server's form, with the time of day
/// [before] had. Null when it is no date.
String? dateValue(String typed, Object? before) {
  final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(typed.trim());
  if (m == null) return null;
  final [y, mo, d] = [for (var i = 1; i < 4; i++) int.parse(m[i]!)];
  final t = DateTime.utc(y, mo, d);
  if (y < 1 || t.month != mo || t.day != d) return null;
  final time = before is String && before.length > 10 ? before.substring(10) : 'T00:00:00.0000000Z';
  return '${'$y'.padLeft(4, '0')}-${'$mo'.padLeft(2, '0')}-${'$d'.padLeft(2, '0')}$time';
}

bool sameValue(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  // The server leaves out what is empty.
  bool empty(Object? v) => v == null || v == '' || v is List && v.isEmpty || v is Map && v.isEmpty;
  return empty(a) && empty(b) || jsonEncode(a) == jsonEncode(b);
}

/// Names out of a `{Name}` list, for comparing: the server fills in ids.
Object? _comparable(String key, Object? v) => switch (key) {
  'ArtistItems' || 'AlbumArtists' || 'Studios' => (v as List?)?.map((e) => '${(e as Map)['Name']}').toList(),
  'People' => (v as List?)?.map((e) => [(e as Map)['Name'], e['Role'] ?? '', e['Type'] ?? 'Unknown']).toList(),
  'Taglines' => (v as List?)?.take(1).toList(),
  'PremiereDate' || 'EndDate' || 'DateCreated' => v is String ? DateTime.tryParse(v)?.millisecondsSinceEpoch ?? v : v,
  _ => v,
};
bool sameField(String key, Object? a, Object? b) => sameValue(_comparable(key, a), _comparable(key, b));

/// Edited fields the server's copy no longer has as they were when loaded:
/// someone else changed them meanwhile.
List<String> conflicts(Item loaded, Item fresh, Map<String, Object?> edits) => [
  for (final k in edits.keys)
    if (!sameField(k, loaded[k], fresh[k]) && !sameField(k, fresh[k], edits[k])) k,
];

/// Edited fields the server did not keep, from its copy after the save.
List<String> notKept(Item after, Map<String, Object?> edits) {
  // The server lists people, locks and days in an order of its own.
  Object? unordered(String k, Object? v) {
    final c = _comparable(k, v);
    return c is List && const {'People', 'LockedFields', 'AirDays'}.contains(k) ? ([for (final e in c) jsonEncode(e)]..sort()) : c;
  }

  return [
    for (final e in edits.entries)
      if (!sameValue(unordered(e.key, after[e.key]), unordered(e.key, e.value))) e.key,
  ];
}

/// The whole record to send: the server's newest copy with the edits on top.
Item editedItem(Item fresh, Map<String, Object?> edits) {
  final out = {...fresh, ...edits};
  // The server only reads the air time when the air days are there too.
  if (edits.containsKey('AirTime')) out['AirDays'] ??= const <String>[];
  return out;
}

/// What else a save changes, in words, for asking first.
List<String> alsoChanges(Item item, Map<String, Object?> edits) {
  final type = item['Type'];
  final children = switch (type) {
    'Series' => 'its seasons and episodes',
    'Season' => 'its episodes',
    'MusicAlbum' => 'its songs',
    'MusicArtist' => 'the albums and songs in it',
    _ => null,
  };
  final shared = [
    if (edits.containsKey('OfficialRating')) 'parental rating',
    if (edits.containsKey('CustomRating')) 'custom rating',
    if (edits.containsKey('Tags')) 'tags',
  ];
  return [
    if (children != null && type != 'MusicArtist' && shared.isNotEmpty)
      'The ${shared.join(', ')} also ${shared.length == 1 && shared.single != 'tags' ? 'goes' : 'go'} to $children.',
    if (children != null && edits.containsKey('LockData')) '${edits['LockData'] == true ? 'Locking' : 'Unlocking'} it does the same to $children.',
    if (type == 'Series' && edits.containsKey('DisplayOrder'))
      'A new episode order makes the server look up the whole show again, which replaces anything edited and not locked.',
  ];
}
