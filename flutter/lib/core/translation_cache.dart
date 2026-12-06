// Lyric translations kept on disk between sessions, ported from
// desktop/src/core/translation-cache.ts (same entries and rules).
//
// An entry is [key, english, translatedAtMs]; key is "engine|language|line".
// Entries expire 25 days after they were translated, the limit Cascade Server
// keeps SpicyLyrics lyrics under: a translation is derived from the lyric text,
// so it is held no longer. Reading an entry does not extend it.

import 'dart:convert';
import 'dart:io';

typedef TranslationCacheEntry = (String key, String text, int at);

const translationCacheTtlMs = 25 * 24 * 60 * 60 * 1000;
const translationCacheMax = 5000;

bool translationExpired(int at, int now) => !(now - at < translationCacheTtlMs) || at > now + 60000;

/// Entries read from disk (untrusted): malformed and expired ones dropped, the
/// newest [max] kept in their order (oldest first).
List<TranslationCacheEntry> liveTranslationEntries(Object? raw, int now, {int max = translationCacheMax}) {
  if (raw is! List) return const [];
  final ok = <TranslationCacheEntry>[
    for (final e in raw)
      if (e is List &&
          e.length == 3 &&
          e[0] is String &&
          (e[0] as String).isNotEmpty &&
          (e[0] as String).length <= 4000 &&
          e[1] is String &&
          (e[1] as String).length <= 4000 &&
          e[2] is num &&
          (e[2] as num).isFinite &&
          !translationExpired((e[2] as num).toInt(), now))
        (e[0] as String, e[1] as String, (e[2] as num).toInt()),
  ];
  return ok.length > max ? ok.sublist(ok.length - max) : ok;
}

/// The live cache: a map in insertion order (oldest first), saved to [file]
/// a moment after it changes.
class TranslationCache {
  TranslationCache(this.file, {int Function()? clock}) : _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);
  final File file;
  final int Function() _now;
  final _entries = <String, (String, int)>{};
  bool _loaded = false;
  bool _saving = false;

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      for (final (k, t, at) in liveTranslationEntries(jsonDecode(await file.readAsString()), _now())) {
        _entries[k] = (t, at);
      }
    } catch (_) {} // none yet, or unreadable: start empty
  }

  Future<String?> get(String key) async {
    await _load();
    final e = _entries[key];
    if (e == null) return null;
    if (translationExpired(e.$2, _now())) {
      _entries.remove(key);
      return null;
    }
    return e.$1;
  }

  Future<void> put(String key, String text) async {
    await _load();
    _entries
      ..remove(key)
      ..[key] = (text, _now());
    while (_entries.length > translationCacheMax) {
      _entries.remove(_entries.keys.first);
    }
    if (_saving) return;
    _saving = true;
    await Future<void>.delayed(const Duration(seconds: 2));
    _saving = false;
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode([
          for (final e in _entries.entries) [e.key, e.value.$1, e.value.$2],
        ]),
      );
    } catch (_) {} // a cache: losing it costs a re-translate
  }
}
