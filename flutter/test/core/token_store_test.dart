// The secret store is asked once per token per run, and a refusal (a locked
// keyring whose prompt was cancelled) costs one prompt, not one per call.
import 'dart:io';

import 'package:cascade/core/accounts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late List<String> calls;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('cascade-tokens-');
    calls = [];
    TokenStore.resetSecretStore();
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    dir.deleteSync(recursive: true);
  });

  void keyring(Object? Function(MethodCall c) answer) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (c) async {
        calls.add(c.method);
        return answer(c);
      });

  test('a locked keyring asks once, then the file carries every token', () async {
    keyring((_) => throw PlatformException(code: 'KeyringLocked'));
    final store = TokenStore(dir: dir, useSecretStore: true);
    await store.write('a', 'tok-a');
    expect(await store.read('a'), 'tok-a');
    await store.write('b', 'tok-b');
    expect(await TokenStore(dir: dir, useSecretStore: true).read('b'), 'tok-b', reason: 'a second store reads the file too');
    await store.delete('a');
    expect(calls, ['write'], reason: 'one refusal, then no more prompts this run');
    expect(File('${dir.path}/tokens/b.secret').readAsStringSync(), 'tok-b');
  });

  test('a working keyring is read once per token and not rewritten with the same token', () async {
    final kept = <String, String>{};
    keyring((c) {
      final key = c.arguments['key'] as String;
      return switch (c.method) {
        'write' => kept[key] = c.arguments['value'] as String,
        'read' => kept[key],
        'delete' => kept.remove(key),
        _ => null,
      };
    });
    final store = TokenStore(dir: dir, useSecretStore: true);
    await store.write('a', 'tok-a');
    await store.write('a', 'tok-a');
    expect(await store.read('a'), 'tok-a');
    expect(await store.read('a'), 'tok-a');
    expect(calls, ['write'], reason: 'the write fills the cache, so reads never ask');
    final fresh = TokenStore(dir: dir, useSecretStore: true);
    expect(await fresh.read('a'), 'tok-a');
    expect(await fresh.read('a'), 'tok-a');
    expect(calls, ['write', 'read'], reason: 'a new run reads once');
    await fresh.delete('a');
    expect(await fresh.read('a'), isNull);
    expect(File('${dir.path}/tokens/a.secret').existsSync(), isFalse, reason: 'nothing on disk while the keyring works');
  });
}
