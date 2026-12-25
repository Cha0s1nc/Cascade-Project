// A song's file and tags, and asking the server to read them again: the
// desktop's Media info and Refresh metadata menu entries.
import 'package:flutter/material.dart';

import 'package:cascade/core/log.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/widgets.dart';

/// The rows for a server item, without the ones it has nothing for.
List<(String, String)> mediaInfoRows(Map d, String Function(DateTime) date) {
  final audio = (d['MediaStreams'] as List? ?? const []).whereType<Map>().where((s) => s['Type'] == 'Audio').firstOrNull ?? const {};
  // Offline the file's details are only on its source.
  final source = (d['MediaSources'] as List? ?? const []).whereType<Map>().firstOrNull ?? const {};
  final artists = (d['Artists'] as List? ?? const []).join(', ');
  final ticks = d['RunTimeTicks'] as num?, rate = audio['BitRate'] as num?, size = (d['Size'] ?? source['Size']) as num?;
  final added = DateTime.tryParse('${d['DateCreated']}')?.toLocal(), plays = (d['UserData'] as Map?)?['PlayCount'] as num? ?? 0;
  final rows = <(String, Object?)>[
    ('Title', d['Name']),
    ('Artist', artists.isEmpty ? d['AlbumArtist'] : artists),
    ('Album', d['Album']),
    ('Year', d['ProductionYear']),
    ('Track', d['IndexNumber']),
    ('Duration', ticks == null ? null : fmt(ticks / 1e7)),
    ('Bitrate', rate == null ? null : '${(rate / 1000).round()} kbps'),
    ('Codec', (audio['Codec'] as String?)?.toUpperCase()),
    ('Container', ((d['Container'] ?? source['Container']) as String?)?.toUpperCase()),
    ('Sample rate', audio['SampleRate'] == null ? null : '${audio['SampleRate']} Hz'),
    ('Channels', audio['Channels']),
    ('Size', size == null ? null : '${(size / (1 << 20)).toStringAsFixed(1)} MB'),
    ('Added', added == null ? null : date(added)),
    ('Played', plays == 0 ? 'Never' : '$plays×'),
  ];
  return [
    for (final (k, v) in rows)
      if (v != null && '$v'.isNotEmpty) (k, '$v'),
  ];
}

Future<void> showMediaInfo(BuildContext context, String id) {
  final item = LibraryScope.read(context).item(id);
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: K.panel,
      title: Text('Media info', style: Txt.section()),
      content: SizedBox(
        width: 380,
        child: FutureBuilder(
          future: item,
          builder: (ctx, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));
            }
            final d = snap.data;
            if (d == null) return Text('Could not load this${snap.hasError ? ': ${snap.error}' : '.'}', style: ts(13, c: K.error));
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  for (final (k, v) in mediaInfoRows(d, MaterialLocalizations.of(ctx).formatMediumDate))
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 104,
                          child: Text(k, style: ts(13, c: K.text3)),
                        ),
                        Expanded(child: SelectableText(v, style: ts(13))),
                      ],
                    ),
                ],
              ),
            );
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
    ),
  );
}

const refreshMetadataLabel = 'Refresh metadata';

/// Has the server look for missing tags and art again; nothing it has is replaced.
Future<void> refreshMetadata(BuildContext context, String id) async {
  final j = LibraryScope.read(context).jf;
  if (j == null) return;
  try {
    await j.post('/Items/$id/Refresh', null, {
      'MetadataRefreshMode': 'FullRefresh',
      'ImageRefreshMode': 'FullRefresh',
      'ReplaceAllMetadata': false,
      'ReplaceAllImages': false,
    });
    if (context.mounted) toast(context, 'Metadata refresh queued');
  } catch (e) {
    log('refresh metadata: $e');
    if (context.mounted) toast(context, 'Could not queue a metadata refresh: $e', error: true);
  }
}
