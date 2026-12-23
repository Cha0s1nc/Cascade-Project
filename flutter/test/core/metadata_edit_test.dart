import 'package:cascade/core/metadata_edit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const song = {
    'Id': 's',
    'Type': 'Audio',
    'Name': 'Earfquake',
    'ArtistItems': [
      {'Name': 'Tyler, The Creator', 'Id': 'a1'},
    ],
    'PremiereDate': '2019-05-17T00:00:00.0000000Z',
    'Unknown': {'kept': true},
  };

  test('a save sends the whole record, with only the edits changed', () {
    final sent = editedItem({...song}, {'Name': 'EARFQUAKE'});
    expect(sent, {...song, 'Name': 'EARFQUAKE'});
    // The server ignores an air time that comes without air days.
    expect(editedItem({'Type': 'Series'}, {'AirTime': '21:00'})['AirDays'], isEmpty);
  });

  test('every type has a title, and only its own fields', () {
    for (final t in editableTypes) {
      final fields = fieldsFor({'Type': t}, 12);
      expect(fields.where((f) => f.key == 'Name'), hasLength(1), reason: t);
      expect(fields.map((f) => f.key).toSet(), hasLength(fields.length), reason: '$t has a field twice');
    }
    bool has(Map<String, dynamic> i, String k, [int v = 12]) => fieldsFor(i, v).any((f) => f.key == k);
    expect(has({'Type': 'Movie'}, 'ArtistItems'), isFalse);
    expect(has({'Type': 'Movie'}, 'OriginalLanguage', 10), isFalse);
    expect(has({'Type': 'Episode', 'ParentIndexNumber': 1}, 'AirsBeforeSeasonNumber'), isFalse);
    expect(has({'Type': 'Episode', 'ParentIndexNumber': 0}, 'AirsBeforeSeasonNumber'), isTrue);
  });

  test('dates keep their time of day, and are checked', () {
    expect(dateValue('2024-5-9', '2019-05-17T22:30:00.0000000Z'), '2024-05-09T22:30:00.0000000Z');
    expect(dateValue('2024-05-09', null), '2024-05-09T00:00:00.0000000Z');
    expect(dateValue('2024-02-31', null), isNull);
    expect(dateValue('May 2024', null), isNull);
  });

  test('a field someone else changed meanwhile is a conflict, other fields are not', () {
    final fresh = {...song, 'Name': 'Theirs', 'Overview': 'New'};
    expect(conflicts(song, fresh, {'Name': 'Mine'}), ['Name']);
    expect(conflicts(song, fresh, {'Name': 'Theirs'}), isEmpty);
    expect(conflicts(song, fresh, {'Album': 'IGOR'}), isEmpty);
  });

  test('what the server did not keep is told apart from what it wrote its own way', () {
    // It fills in ids, drops empty values and sorts people.
    final after = {
      'ArtistItems': [
        {'Name': 'New', 'Id': 'x'},
      ],
      'People': [
        {'Name': 'B', 'Type': 'Director', 'Id': '2'},
        {'Name': 'A', 'Type': 'Actor', 'Role': 'Lead', 'Id': '1'},
      ],
      'CommunityRating': 7.0,
      'PremiereDate': '2024-05-09T00:00:00Z',
      'Name': 'Old',
    };
    expect(
      notKept(after, {
        'ArtistItems': [
          {'Name': 'New'},
        ],
        'People': [
          {'Name': 'A', 'Type': 'Actor', 'Role': 'Lead'},
          {'Name': 'B', 'Type': 'Director', 'Role': ''},
        ],
        'CommunityRating': 7,
        'PremiereDate': '2024-05-09T00:00:00.0000000Z',
        'Overview': null,
        'Name': 'New name',
      }),
      ['Name'],
    );
  });

  test('changes that spread to other items are named', () {
    expect(alsoChanges({'Type': 'Audio'}, {'Tags': [], 'LockData': true}), isEmpty);
    expect(alsoChanges({'Type': 'Series'}, {'OfficialRating': 'TV-MA'}).single, contains('seasons and episodes'));
    expect(alsoChanges({'Type': 'Series'}, {'DisplayOrder': 'dvd'}).single, contains('whole show'));
    expect(alsoChanges({'Type': 'MusicAlbum'}, {'LockData': true}).single, contains('its songs'));
  });

  test('a value the server does not list stays a choice', () {
    expect(choicesFor('OfficialRating', const {}, 'XYZ').keys, ['', 'XYZ']);
  });
}
