import 'dart:io';

import 'package:cascade/core/accounts.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// A server nothing answers on, so a sign-out's request fails at once.
const _server = 'http://127.0.0.1:9';

Jellyfin _signedIn(String userId, String name, String token) =>
    Jellyfin(_server, newId(), token: token, userId: userId, userName: name);

void main() {
  test('the single sign-in from before becomes the first account, its token out of the settings', () async {
    SharedPreferences.setMockInitialValues({'server': _server, 'token': 'tok-a', 'userId': 'ua', 'userName': 'Ann', 'deviceId': 'dev-old'});
    final accounts = Accounts(TokenStore.memory());
    final session = await accounts.load();
    final p = await SharedPreferences.getInstance();
    expect(session?.token, 'tok-a');
    expect(session?.deviceId, 'dev-old', reason: 'the old session keeps its device id');
    expect(accounts.active?.downloads, 'downloads', reason: 'the downloads that were there stay put');
    expect(p.getString('token'), isNull);
    expect(await accounts.tokens.read(accounts.active!.id), 'tok-a');
  });

  test('each account has its own device id, downloads and account settings', () async {
    SharedPreferences.setMockInitialValues({});
    final accounts = Accounts(TokenStore.memory());
    await accounts.load();
    final ann = await accounts.add(_signedIn('ua', 'Ann', 'tok-a'));
    final p = await SharedPreferences.getInstance();
    await p.setString('lastQueue', '{"ids":["s1"]}');
    await p.setStringList('libraryIds', ['lib-1']);
    await p.setString('themeMode', 'light'); // the computer's, shared

    final bob = await accounts.add(_signedIn('ub', 'Bob', 'tok-b'));
    expect(bob.deviceId, isNot(ann.deviceId));
    expect(bob.downloads, isNot(ann.downloads));
    expect(accounts.activeId, bob.id);
    expect(p.getString('lastQueue'), isNull, reason: "Bob does not get Ann's queue");
    expect(p.getStringList('libraryIds'), isNull);
    expect(p.getString('themeMode'), 'light');

    await p.setString('lastQueue', '{"ids":["s9"]}');
    final back = await accounts.activate(ann);
    expect(back?.token, 'tok-a');
    expect(p.getString('lastQueue'), '{"ids":["s1"]}');
    expect(p.getStringList('libraryIds'), ['lib-1']);
    expect(bob.saved['lastQueue'], '{"ids":["s9"]}');

    // Saved and read back, as on the next launch.
    final again = Accounts(accounts.tokens);
    expect((await again.load())?.userId, 'ua');
    expect(again.list.map((a) => a.userName), ['Ann', 'Bob']);
  });

  test('signing in again as a saved account reuses it', () async {
    SharedPreferences.setMockInitialValues({});
    final accounts = Accounts(TokenStore.memory());
    await accounts.load();
    final ann = await accounts.add(_signedIn('ua', 'Ann', 'tok-a'));
    await accounts.signOut(ann);
    expect(await accounts.activate(ann), isNull, reason: 'signed out: the sign-in screen');
    final again = await accounts.add(_signedIn('ua', 'Ann', 'tok-a2'));
    expect(again.id, ann.id);
    expect(accounts.list, hasLength(1));
    expect(again.signedOut, isFalse);
    expect(await accounts.tokens.read(ann.id), 'tok-a2');
  });

  test('removing an account deletes its token, settings and downloads', () async {
    SharedPreferences.setMockInitialValues({});
    final support = await Directory.systemTemp.createTemp('cascade-accounts');
    addTearDown(() => support.delete(recursive: true));
    final accounts = Accounts(TokenStore.memory());
    await accounts.load();
    final ann = await accounts.add(_signedIn('ua', 'Ann', 'tok-a'));
    final bob = await accounts.add(_signedIn('ub', 'Bob', 'tok-b'));
    final bobFolder = Directory('${support.path}/${bob.downloads}')..createSync();
    await accounts.activate(ann);

    await accounts.remove(ann, support: support);
    expect(accounts.list, hasLength(2), reason: 'not the active one');

    await accounts.remove(bob, support: support);
    expect(accounts.list.map((a) => a.id), [ann.id]);
    expect(await accounts.tokens.read(bob.id), isNull);
    expect(bobFolder.existsSync(), isFalse);
    expect(accounts.nextAfter(ann), isNull);
  });
}
