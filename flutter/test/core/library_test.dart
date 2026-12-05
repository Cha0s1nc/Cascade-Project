import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('a server that was down at launch is tried again until it answers', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var up = false, loaded = 0;
    final jf = Jellyfin(
      'https://jf.test',
      'D',
      token: 'T',
      userId: 'U',
      client: MockClient((req) async {
        if (!up) throw const SocketException('Connection refused');
        final body = switch (req.url.path) {
          '/UserViews' => {
            'Items': [
              {'Id': 'm', 'CollectionType': 'music'},
            ],
          },
          '/Users/U' => {'Policy': <String, Object>{}},
          _ => {'Items': <Object>[]},
        };
        return http.Response(jsonEncode(body), 200);
      }),
    );
    final lib = Library()..onLoaded = () => loaded++;
    await lib.use(jf);
    expect(lib.error, contains('trying again in 5 s'));
    expect(loaded, 0);

    up = true;
    await tester.pump(const Duration(seconds: 6));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(lib.error, isNull);
    expect(lib.musicLibs, hasLength(1));
    expect(loaded, 1);
    lib.dispose();
  });

  testWidgets('admin and delete rights never carry over to the next sign-in', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var bobUp = false;
    Jellyfin account(String user, Map policy, bool Function() up) => Jellyfin(
      'https://jf.test',
      'D',
      token: 'T-$user',
      userId: user,
      client: MockClient((req) async {
        if (!up()) throw const SocketException('Connection refused');
        final body = switch (req.url.path) {
          '/UserViews' => {'Items': <Object>[]},
          final p when p == '/Users/$user' => {'Policy': policy},
          _ => {'Items': <Object>[]},
        };
        return http.Response(jsonEncode(body), 200);
      }),
    );
    final lib = Library();
    await lib.use(account('ann', {'IsAdministrator': true}, () => true));
    expect((lib.isAdmin, lib.canDelete), (true, true));

    // Bob's server is down: Ann's rights must not stay on screen meanwhile.
    await lib.use(account('bob', {'EnableContentDeletion': false}, () => bobUp));
    expect((lib.isAdmin, lib.canDelete), (false, false));

    bobUp = true;
    await tester.pump(const Duration(seconds: 6));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(lib.error, isNull);
    expect((lib.isAdmin, lib.canDelete), (false, false));
    lib.dispose();
  });
}
