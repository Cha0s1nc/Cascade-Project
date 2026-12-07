// Ported from desktop/test/font.test.ts. The desktop resolves to a CSS stack;
// here a preset resolves to families tried in order, null meaning the app's own.
import 'package:cascade/core/font.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sanitizeFontName strips anything outside letters, digits, spaces and hyphens', () {
    expect(sanitizeFontName('Comic Sans MS'), 'Comic Sans MS');
    expect(sanitizeFontName('Fira Code'), 'Fira Code');
    expect(sanitizeFontName('"; } body { display:none'), '  body  displaynone');
    expect(sanitizeFontName("Evil'); DROP TABLE fonts;--"), 'Evil DROP TABLE fonts--');
  });

  test('sanitizeFontName caps length and rejects non-strings', () {
    expect(sanitizeFontName('a' * 200).length, 60);
    expect(sanitizeFontName(null), '');
    expect(sanitizeFontName(42), '');
    expect(sanitizeFontName('   '), '');
  });

  test('a known preset gives its families, ending on Inter', () {
    expect(resolveUiFont('serif'), const UiFont('Georgia', ['Times New Roman', 'Liberation Serif', 'DejaVu Serif', 'Inter']));
    expect(resolveUiFont('sans')!.family, 'Helvetica');
    expect(resolveUiFont('mono')!.fallback.last, 'Inter');
  });

  test('system, unknown or missing presets mean the app\'s own font', () {
    for (final p in ['system', null, 'a-stale-preset-id-from-an-old-build', 42]) {
      expect(resolveUiFont(p), isNull, reason: '$p');
    }
  });

  test('a custom name is cleaned; nothing usable left means the app\'s own font', () {
    expect(resolveUiFont('custom', 'Fira Code'), const UiFont('Fira Code', ['Inter']));
    expect(resolveUiFont('custom', 'Evil"); } * { color: red')!.family, 'Evil    color red');
    expect(resolveUiFont('custom', ''), isNull);
    expect(resolveUiFont('custom'), isNull);
    expect(resolveUiFont('custom', ';{}/*"'), isNull);
  });
}
