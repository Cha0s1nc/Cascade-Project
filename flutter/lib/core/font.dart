// The interface font, a port of desktop/src/core/font.ts, stored as Electron
// stores it: `uiFont`, JSON text {"preset": ..., "custom": ...}. The preset
// ids are the desktop's; each maps to families this platform may have, tried
// in order, then Cascade's own. A custom name is a font installed on this
// computer, cleaned the way the desktop cleans it.
//
// "system" is each app's own default: the system font on the desktop, Inter
// (Hanken Grotesk for headings) and the system font for lyrics here.

/// The desktop's preset ids, in its order, with the families each stands for.
const fontPresets = <String, List<String>>{
  'system': [],
  'sans': ['Helvetica', 'Arial', 'Liberation Sans', 'DejaVu Sans'],
  'serif': ['Georgia', 'Times New Roman', 'Liberation Serif', 'DejaVu Serif'],
  'mono': ['SF Mono', 'Menlo', 'Cascadia Code', 'Consolas', 'Fira Code', 'DejaVu Sans Mono', 'Liberation Mono'],
};

/// Letters, digits, spaces and hyphens only, at most 60 characters: what a
/// family name ever needs (font.ts sanitizeFontName).
String sanitizeFontName(Object? input) {
  if (input is! String) return '';
  final t = input.trim();
  return (t.length > 60 ? t.substring(0, 60) : t).replaceAll(RegExp(r'[^A-Za-z0-9 \-]'), '');
}

/// A font to draw with: [family] first, then [fallback] in order.
class UiFont {
  const UiFont(this.family, this.fallback);
  final String family;
  final List<String> fallback;

  @override
  bool operator ==(Object other) => other is UiFont && other.family == family && other.fallback.join('|') == fallback.join('|');
  @override
  int get hashCode => Object.hash(family, fallback.join('|'));
}

/// A stored (preset, custom name) pair as a font, or null for the app's own.
/// An unknown preset (from a build with other presets) and a custom name with
/// nothing usable left both mean the app's own.
UiFont? resolveUiFont(Object? preset, [Object? custom]) {
  if (preset == 'custom') {
    final name = sanitizeFontName(custom);
    return name.isEmpty ? null : UiFont(name, const ['Inter']);
  }
  final families = preset is String ? fontPresets[preset] : null;
  if (families == null || families.isEmpty) return null;
  return UiFont(families.first, [...families.skip(1), 'Inter']);
}
