import 'dart:io';

import 'package:cascade/core/mac_update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only a writable bundle outside a disk image or translocation is swapped', () {
    bool yes(String _) => true;
    expect(macInPlaceBlocker('/Applications/Cascade.app', yes), isNull);
    expect(macInPlaceBlocker('/Users/me/Applications/Cascade.app', yes), isNull);
    expect(macInPlaceBlocker('/Volumes/Cascade/Cascade.app', yes), contains('disk image'));
    expect(macInPlaceBlocker('/private/var/folders/x/AppTranslocation/ABC/d/Cascade.app', yes), contains('temporary copy'));
    expect(macInPlaceBlocker('/opt/cascade/cascade', yes), contains('not running from an app bundle'));
    expect(macInPlaceBlocker('/Applications/Cascade.app', (dir) => dir != '/Applications'), contains('cannot write to /Applications'));
  });

  test('the new app is staged and the old one set aside in the same folder', () {
    final p = macSwapPaths('/Applications/Cascade.app', '2.5.0-b1');
    expect(p.staged, '/Applications/.Cascade-update-2.5.0-b1.app');
    expect(p.backup, '/Applications/.Cascade-previous.app');
  });

  test('an update has the app\'s own ID or its next one, and nothing else', () {
    const was = 'xyz.chaosinc.cascade';
    expect(macAcceptsId(was, was), isTrue);
    expect(macAcceptsId(was, nextBundleId), isTrue);
    expect(macAcceptsId(nextBundleId, nextBundleId), isTrue);
    expect(macAcceptsId(nextBundleId, was), isFalse);
    for (final other in ['dev.fallwater.crosscurrent', 'dev.fallwater', 'com.example.app', '']) {
      expect(macAcceptsId(was, other), isFalse, reason: other);
    }
  });

  group('the swap script', () {
    late Directory dir, bin;
    late String target, staged, backup, log, opened;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('cascade-swap-test-');
      // A stand-in for open(1), so the test launches nothing.
      bin = Directory('${dir.path}/bin')..createSync();
      opened = '${dir.path}/opened';
      File('${bin.path}/open').writeAsStringSync('#!/bin/sh\necho "\$1" > "$opened"\n');
      Process.runSync('chmod', ['755', '${bin.path}/open']);
      target = '${dir.path}/Cascade.app';
      staged = '${dir.path}/.Cascade-update-2.5.0.app';
      backup = '${dir.path}/.Cascade-previous.app';
      log = '${dir.path}/cascade-update.log';
      Directory(target).createSync();
      File('$target/which').writeAsStringSync('old');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<void> swap() async {
      final script = File('${dir.path}/swap.sh')..writeAsStringSync(macSwapScript);
      // A process that has already quit.
      final gone = await Process.start('true', const []);
      await gone.exitCode;
      final r = await Process.run('/bin/sh', [script.path, '${gone.pid}', target, staged, backup, log], environment: {'PATH': '${bin.path}:${Platform.environment['PATH']}'});
      expect(r.exitCode, 0, reason: File(log).readAsStringSync());
    }

    test('moves the new app in, removes the old one and relaunches', () async {
      Directory(staged).createSync();
      File('$staged/which').writeAsStringSync('new');
      await swap();
      expect(File('$target/which').readAsStringSync(), 'new');
      expect(Directory(staged).existsSync(), isFalse);
      expect(Directory(backup).existsSync(), isFalse);
      expect(File(opened).readAsStringSync().trim(), target);
      expect(File(log).readAsStringSync(), contains('installed $target'));
    });

    test('puts the old app back when the new one cannot move in', () async {
      // No staged app at all: the second mv fails.
      await swap();
      expect(File('$target/which').readAsStringSync(), 'old');
      expect(Directory(backup).existsSync(), isFalse);
      expect(File(log).readAsStringSync(), contains('restoring the old one'));
      expect(File(opened).readAsStringSync().trim(), target);
    });
  }, skip: Platform.isWindows ? 'POSIX sh' : null);
}
