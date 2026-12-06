// Ported from desktop/test/translation-cache.test.ts.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/translation_cache.dart';
import 'package:flutter_test/flutter_test.dart';

const now = 1800000000000;
const day = 24 * 60 * 60 * 1000;

void main() {
  test('an entry lasts 25 days from when it was translated', () {
    expect(translationExpired(now - 24 * day, now), isFalse);
    expect(translationExpired(now - translationCacheTtlMs, now), isTrue);
    expect(translationExpired(now + day, now), isTrue, reason: 'from the future: the clock was wrong');
  });

  test('loaded entries: malformed and expired ones dropped, order kept', () {
    final raw = [
      ['apple|ja|a', 'A', now - 30 * day],
      ['apple|ja|b', 'B', now - day],
      'junk', ['x'], ['', 'empty key', now], ['k', 5, now], ['k', 'nan', double.nan], //
      ['mozilla|ko|c', 'C', now],
    ];
    expect(liveTranslationEntries(raw, now), [('apple|ja|b', 'B', now - day), ('mozilla|ko|c', 'C', now)]);
  });

  test('loaded entries: capped to the newest, and anything not a list is empty', () {
    final raw = [
      for (final i in [1, 2, 3]) ['k$i', 't$i', now],
    ];
    expect(liveTranslationEntries(raw, now, max: 2).map((e) => e.$1), ['k2', 'k3']);
    for (final junk in [null, <String, Object>{}, 'x', 42]) {
      expect(liveTranslationEntries(junk, now), isEmpty);
    }
  });

  test('the live cache reads what was saved and forgets what expired', () async {
    final dir = Directory.systemTemp.createTempSync('cascade-tcache-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/translations.json')
      ..writeAsStringSync(
        jsonEncode([
          ['mozilla|ja|old', 'Old', now - 30 * day],
          ['mozilla|ja|x', 'X', now - day],
        ]),
      );
    final cache = TranslationCache(file, clock: () => now);
    expect(await cache.get('mozilla|ja|x'), 'X');
    expect(await cache.get('mozilla|ja|old'), isNull);
    await cache.put('apple|ja|y', 'Y');
    expect(jsonDecode(file.readAsStringSync()), [
      ['mozilla|ja|x', 'X', now - day],
      ['apple|ja|y', 'Y', now],
    ]);
  });
}
