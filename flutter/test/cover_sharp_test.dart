// Now Playing's cover: the server's picture at the size it shows on this
// screen, over the 300 px copy the lists share.
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _url = 'http://server/Items/a1/Images/Primary?tag=abc&maxWidth=300&quality=90';

void main() {
  test('the width asked for covers the pixels, in steps, 1200 at most', () {
    String? width(double px, {int have = 300}) => Uri.tryParse(sharperImage(_url, px, have: have) ?? '')?.queryParameters['maxWidth'];
    expect(width(280), isNull, reason: 'the small copy is enough');
    expect(width(300), isNull);
    expect(width(301), '600');
    expect(width(680), '900', reason: 'a 340 pt cover on a Retina screen');
    expect(width(1170), '1200');
    expect(width(3000), '1200');
    expect(width(560, have: 600), isNull, reason: 'the downloaded cover is enough');
    expect(width(680, have: 600), '900');
    expect(sharperImage('http://server/CascadeServer/ArtLink/Album/a1', 900), isNull, reason: 'no width to ask for');
    expect(sharperImage(_url, 900), contains('tag=abc&maxWidth=900&quality=90'));
  });

  testWidgets('a sharp cover asks for both copies, a plain one for the small', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 2;
    final lib = Library();
    Future<List<String>> asked({double? sharp}) async {
      await tester.pumpWidget(
        LibraryScope(
          library: lib,
          child: MaterialApp(
            home: Cover(const [Colors.red, Colors.blue], image: _url, size: 340, sharp: sharp),
          ),
        ),
      );
      return [for (final i in tester.widgetList<Image>(find.byType(Image))) (i.image as NetworkImage).url];
    }

    expect(await asked(), [_url]);
    expect(await asked(sharp: 340), [_url, _url.replaceFirst('=300', '=900')]);
    lib.dispose();
  });
}
