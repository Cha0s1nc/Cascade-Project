// The series page shows one season at a time: in order with Specials last,
// opening on the first with an episode left to watch.
import 'package:cascade/ui/pages/browse.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> ep(int season, int n, {bool played = false}) => {
  'Id': 's${season}e$n',
  'ParentIndexNumber': season,
  'IndexNumber': n,
  'UserData': {'Played': played},
};

void main() {
  test('seasons in order, Specials last, opening on the next to watch', () {
    final s = seasonsOf([ep(0, 1), ep(2, 1), ep(1, 1, played: true), ep(1, 2, played: true), ep(2, 2)]);
    expect(s.seasons, [1, 2, 0]);
    expect(s.first, 2, reason: 'season 1 is watched; an unwatched special does not count');
    expect(s.bySeason[1]!.map((e) => e['IndexNumber']), [1, 2]);
  });

  test('all watched opens on the first season; only Specials opens on them', () {
    expect(seasonsOf([ep(1, 1, played: true), ep(2, 1, played: true)]).first, 1);
    expect(seasonsOf([ep(0, 1)]).first, 0);
    expect(seasonsOf(const []).first, 0);
  });
}
