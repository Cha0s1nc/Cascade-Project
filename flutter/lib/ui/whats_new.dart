// What's New: once on the first launch of each version, the handover from the
// classic app included, the version's `### Flutter` section of CHANGELOG.md.
// CI copies CHANGELOG.md into assets/whats-new/ before each build (T079), so a
// local build without it, or a version with no Flutter section, shows nothing.
//
// The look is wizard-tuning.html's What's New mode with its defaults: the
// wizard's card, a hero of blurred blobs behind the icon, then the notes.
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/jellyfin.dart' show appVersion;
import 'package:cascade/core/library.dart';
import 'package:cascade/core/update_release.dart' show isReleaseVersion;
import 'package:cascade/core/updater.dart' show openLink;
import 'package:cascade/ui/widgets.dart';

const whatsNewSeenKey = 'whatsNewSeen';
const changelogAsset = 'assets/whats-new/CHANGELOG.md';
const changelogUrl = 'https://github.com/Cha0s1nc/Cascade-Project/blob/stable/CHANGELOG.md';

/// The Flutter section of [version] (x.y.z) in [changelog], or null when it
/// has none or still holds the skeleton's TODO( placeholder.
// ponytail: headings only, no code-fence awareness; CHANGELOG.md has no fences.
String? flutterNotes(String changelog, String version) {
  var inVersion = false, inFlutter = false;
  final out = <String>[];
  for (final l in changelog.replaceAll('\r\n', '\n').split('\n')) {
    if (l.startsWith('## ')) {
      if (inVersion) break;
      inVersion = l.startsWith('## $version ');
    } else if (!inVersion) {
      continue;
    } else if (l.startsWith('### ')) {
      if (inFlutter) break;
      inFlutter = l.trimRight() == '### Flutter';
    } else if (inFlutter) {
      out.add(l.trimRight());
    }
  }
  final notes = out.join('\n').trim();
  return notes.isEmpty || notes.contains('TODO(') ? null : notes;
}

/// Shows What's New once per version, after the setup wizard. Not after a
/// fresh setup ([wizardShown]): someone new has nothing to compare against.
Future<void> maybeShowWhatsNew(BuildContext context, Library lib, {required bool wizardShown}) async {
  if (lib.demo || lib.jf == null || !isReleaseVersion(appVersion)) return;
  final version = appVersion.split('-').first; // a beta shows its release's notes
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getString(whatsNewSeenKey) == version) return;
  await prefs.setString(whatsNewSeenKey, version);
  if (wizardShown) return;
  final String? notes;
  try {
    notes = flutterNotes(await rootBundle.loadString(changelogAsset), version);
  } catch (_) {
    return; // not bundled: a local build
  }
  if (notes == null || !context.mounted) return;
  await showWhatsNew(context, version, notes);
}

Future<void> showWhatsNew(BuildContext context, String version, String notes) => showDialog<void>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.22),
  builder: (_) => BackdropFilter(
    filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
    child: WhatsNew(version: version, notes: notes),
  ),
);

class WhatsNew extends StatelessWidget {
  const WhatsNew({super.key, required this.version, required this.notes});
  final String version, notes;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: K.panel,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: SizedBox(
        width: 444,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Hero(),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(33, 18, 33, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'CASCADE $version',
                      style: ts(11, w: FontWeight.w600, c: K.text3, ls: 0.88),
                    ),
                    const SizedBox(height: 8),
                    Semantics(header: true, child: Text("What's new", style: Txt.title())),
                    const SizedBox(height: 22),
                    ..._blocks(notes),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(33, 24, 33, 33),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  Pill('Full changelog', primary: false, onTap: () => openLink(changelogUrl)),
                  Pill('Got it', onTap: () => Navigator.pop(context)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Markdown as CHANGELOG.md writes it: `####` headings, `- ` items (a tab or
/// two spaces in for one level down), and paragraphs.
List<Widget> _blocks(String md) {
  final out = <Widget>[];
  final para = <String>[];
  void flush() {
    if (para.isEmpty) return;
    out.add(
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text.rich(_inline(para.join(' ')), style: _body),
      ),
    );
    para.clear();
  }

  for (final raw in md.split('\n')) {
    final item = RegExp(r'^(\s*)[-*+] (.*)$').firstMatch(raw);
    if (raw.trim().isEmpty) {
      flush();
    } else if (raw.startsWith('#')) {
      flush();
      final text = raw.replaceFirst(RegExp(r'^#+\s*'), '');
      out.add(
        Padding(
          padding: EdgeInsets.only(top: out.isEmpty ? 0 : 8, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              text.toUpperCase(),
              style: ts(11, w: FontWeight.w600, c: K.text3, ls: 0.88),
            ),
          ),
        ),
      );
    } else if (item != null) {
      flush();
      final sub = item[1]!.isNotEmpty;
      out.add(
        Padding(
          padding: EdgeInsets.only(left: sub ? 22 : 0, bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.fromLTRB(0, 7, 12, 0),
                decoration: BoxDecoration(color: sub ? K.text3 : K.accent, borderRadius: BorderRadius.circular(3)),
              ),
              Expanded(child: Text.rich(_inline(item[2]!), style: _body)),
            ],
          ),
        ),
      );
    } else {
      para.add(raw.trim());
    }
  }
  flush();
  return out;
}

TextStyle get _body => ts(14, c: K.text, h: 1.4);

/// `**bold**`, `*italic*`, `` `code` `` and `[links](https://…)`.
TextSpan _inline(String text) {
  final spans = <InlineSpan>[];
  var at = 0;
  for (final m in RegExp(r'\*\*(.+?)\*\*|\*(.+?)\*|`([^`]+)`|\[([^\]]+)\]\((https://[^)\s]+)\)').allMatches(text)) {
    if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
    if (m[1] != null)
      spans.add(
        TextSpan(
          text: m[1],
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      );
    if (m[2] != null)
      spans.add(
        TextSpan(
          text: m[2],
          style: const TextStyle(fontStyle: FontStyle.italic),
        ),
      );
    if (m[3] != null)
      spans.add(
        TextSpan(
          text: m[3],
          style: const TextStyle(fontFamily: 'monospace'),
        ),
      );
    if (m[4] != null) {
      final url = m[5]!;
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: Semantics(
            link: true,
            child: Hover(
              onTap: () => openLink(url),
              builder: (_, on) => Text(
                m[4]!,
                style: _body.copyWith(color: K.accent, decoration: on ? TextDecoration.underline : null, decorationColor: K.accent),
              ),
            ),
          ),
        ),
      );
    }
    at = m.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return TextSpan(children: spans);
}

/// The demo's "blobs+icon" hero, 150 high: three blurred blobs behind the icon.
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    Widget blob(Color c, double left, double top) => Positioned(
      left: left,
      top: top,
      child: Container(
        width: 266,
        height: 266,
        decoration: BoxDecoration(color: c.withValues(alpha: 0.75), shape: BoxShape.circle),
      ),
    );
    return SizedBox(
      height: 150,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40, tileMode: TileMode.decal),
              child: Stack(
                clipBehavior: Clip.none,
                children: [blob(const Color(0xFF2B6CB0), -44, -80), blob(const Color(0xFF7CC4FF), 244, -15), blob(const Color(0xFF6E4FF6), 133, 30)],
              ),
            ),
          ),
          Image.asset('assets/icon.png', width: 82, excludeFromSemantics: true),
        ],
      ),
    );
  }
}
