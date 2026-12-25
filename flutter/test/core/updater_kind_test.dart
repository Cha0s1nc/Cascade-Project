import 'package:flutter_test/flutter_test.dart';

import 'package:cascade/core/updater.dart';

void main() {
  UpdateKind? kind(String os, {bool release = true, bool flatpak = false, bool writable = true}) =>
      updateKindFor(release: release, os: os, flatpak: flatpak, writable: () => writable);

  test('a development build never updates', () {
    for (final os in ['windows', 'macos', 'linux', 'android']) {
      expect(kind(os, release: false), isNull, reason: os);
    }
  });

  test('Windows and the Mac install updates themselves', () {
    expect(kind('windows'), UpdateKind.installer);
    expect(kind('macos'), UpdateKind.macBundle);
    expect(kind('android'), isNull);
  });

  test('a Linux tarball swaps itself when its folder can be replaced, and only says so when not', () {
    expect(kind('linux'), UpdateKind.tarball);
    expect(kind('linux', writable: false), UpdateKind.notify);
  });

  test('the Flatpak only says an update is out, and never probes the folder', () {
    expect(updateKindFor(release: true, os: 'linux', flatpak: true, writable: () => fail('probed')), UpdateKind.flatpak);
  });

  test('only the installing kinds install', () {
    expect([for (final k in UpdateKind.values) if (installsItselfFor(k)) k], [UpdateKind.installer, UpdateKind.tarball, UpdateKind.macBundle]);
    expect(installsItselfFor(null), isFalse);
  });
}
