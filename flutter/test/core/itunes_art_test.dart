import 'package:cascade/core/itunes_art.dart';
import 'package:flutter_test/flutter_test.dart';

String art(String n) => 'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/$n/100x100bb.jpg';
String big(String n) => art(n).replaceFirst('100x100bb', '600x600bb');
Map<String, String> r(String album, String artist) => {'collectionName': album, 'artistName': artist, 'artworkUrl100': art(album)};

// The desktop's itunes-art.test.ts cases, ported.
void main() {
  test('an exact album match beats the more relevant-looking first hit', () {
    expect(pickItunesArt([r('Hip Hop Takes On - Demon Days: The Tribute', 'Various Artists'), r('Demon Days', 'Gorillaz')], 'Gorillaz', 'Demon Days'), big('Demon Days'));
  });

  test('punctuation and accents do not block a match', () {
    expect(pickItunesArt([r('DAMN.', 'Kendrick Lamar')], 'Kendrick Lamar', 'Damn'), isNotNull);
    expect(pickItunesArt([r('Café Bleu', 'The Style Council')], 'The Style Council', 'Cafe Bleu'), isNotNull);
    expect(pickItunesArt([r('Ágætis byrjun', 'Sigur Rós')], 'Sigur Rós', 'Ágætis byrjun'), isNotNull);
  });

  test('an edition suffix matches but loses to the plain album', () {
    final results = [r('Kid A (Deluxe Edition)', 'Radiohead'), r('Kid A', 'Radiohead')];
    expect(pickItunesArt(results, 'Radiohead', 'Kid A'), big('Kid A'));
    expect(pickItunesArt([results[0]], 'Radiohead', 'Kid A'), isNotNull);
  });

  test('the same title by another act is not the album', () {
    expect(pickItunesArt([r('Home', 'Some Other Band'), r('Home', 'The Wanted')], 'The Wanted', 'Home'), big('Home'));
    expect(pickItunesArt([r('Home', 'Some Other Band')], 'The Wanted', 'Home'), isNull);
    expect(pickItunesArt([r('Home', 'The Wanted')], 'Various Artists', 'Home'), isNotNull);
  });

  test("someone else's same-titled single does not pass", () {
    final hits = [r('READY OR NOT! (Breakcore Re-Make) - Single', 'BestBud'), r('Ready or Not - Single', 'Drake Liddell'), r('Ready_or_Not - Single', 'Drake J')];
    expect(pickItunesArt(hits, 'brakence', 'ready or noT'), isNull);
    expect(pickItunesArt([r('ready or noT - Single', 'brakence')], 'brakence', 'ready or noT'), isNotNull);
  });

  test('no match, no art', () {
    expect(pickItunesArt([r('Greatest Hits', 'Queen')], 'Boards of Canada', 'Geogaddi'), isNull);
    expect(pickItunesArt(null, 'Anyone', 'Anything'), isNull);
    expect(pickItunesArt([r('Whatever', 'Aphex Twin')], 'Autechre', ''), isNull);
    expect(pickItunesArt([r('Whatever', 'Aphex Twin')], 'Aphex Twin', ''), isNotNull);
  });

  test('collectionArtistName wins, and a result with no art is skipped', () {
    expect(pickItunesArt([{'collectionName': 'Watch the Throne', 'collectionArtistName': 'JAY-Z & Kanye West', 'artistName': 'Nobody', 'artworkUrl100': art('wtt')}], 'JAY-Z & Kanye West', 'Watch the Throne'), isNotNull);
    expect(pickItunesArt([{'collectionName': 'Kid A', 'artistName': 'Radiohead'}, r('Kid A', 'Radiohead')], 'Radiohead', 'Kid A'), big('Kid A'));
  });

  test('artist spellings', () {
    expect(itunesArtistMatches('Panic! At the Disco', 'Panic! At The Disco'), isTrue);
    expect(itunesArtistMatches('JAY-Z & Kanye West', 'JAY Z & Kanye West'), isTrue);
    expect(itunesArtistMatches('géraud', 'Panic! At The Disco'), isFalse);
    expect(itunesArtistMatches('anything', ''), isTrue);
    expect(pickItunesArt([r("a fever you can't sweat out, but lofi", 'géraud'), r('The Getaway', 'Red Hot Chili Peppers')], 'Panic! At The Disco', "A Fever You Can't Sweat Out"), isNull);
  });
}
