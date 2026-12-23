// How a video plays from the server: the original file, or the server's
// converted version when the quality setting, or a file this device cannot
// play, needs one. Also its subtitles and the seek bar's thumbnails. Rules
// and requests only; ui/video_player.dart does the playing.
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/offline_video.dart' show downloadSubtitleProfiles;
import 'package:cascade/core/playback.dart' show defaultMaxBitrate;

/// Music's steps end at 320 kbps, which no film survives, so video has its
/// own. The server picks the picture size that suits the bitrate.
const videoQualitySteps = {defaultMaxBitrate: 'Original', 20000000: '20 Mbps', 10000000: '10 Mbps', 4000000: '4 Mbps', 1500000: '1.5 Mbps'};

/// mpv plays nearly everything as it is. What it cannot, or what is over the
/// cap, comes as H.264 over HLS: the playlist covers the whole film, so times
/// and seeking are the original's, and the server throttles it and deletes
/// what was watched (one long file fills its disk). In TS segments, because
/// after a seek mpv throws away every MP4 one Jellyfin 12 sends, for good.
Map<String, Object?> videoProfile(int maxBitrate) => {
  'Name': 'Cascade Flutter',
  'MaxStreamingBitrate': maxBitrate,
  'DirectPlayProfiles': [
    {'Type': 'Video'},
  ],
  'TranscodingProfiles': [
    {
      'Type': 'Video',
      'Container': 'ts',
      'VideoCodec': 'h264',
      'AudioCodec': 'aac,ac3,eac3',
      'Protocol': 'hls',
      'Context': 'Streaming',
      'MaxAudioChannels': '6',
    },
  ],
  'ContainerProfiles': const [],
  'CodecProfiles': const [],
  'SubtitleProfiles': downloadSubtitleProfiles,
};

/// [streams] is the playing version's MediaStreams; [audioIndex] the one of
/// them a converted stream carries.
typedef VideoStream = ({String url, bool direct, String? playSessionId, String? mediaSourceId, List<Map> streams, int? audioIndex});

/// Asks the server how to play [itemId]. [convert] insists on a converted
/// version, for a file that would not play. [audioIndex] and [burnIn] (a
/// picture subtitle) are MediaStreams indexes of [mediaSourceId], and mean a
/// converted version too. Without them a server that will not say, or that
/// may not convert, still gets asked for the original.
Future<VideoStream> resolveVideo(
  Jellyfin jf,
  String itemId,
  int maxBitrate, {
  bool convert = false,
  String? mediaSourceId,
  int? audioIndex,
  int? burnIn,
}) async {
  final mustConvert = convert || audioIndex != null || burnIn != null;
  Map? info;
  try {
    info =
        await jf.post(
              '/Items/$itemId/PlaybackInfo',
              {
                'UserId': jf.userId,
                'MaxStreamingBitrate': maxBitrate,
                'DeviceProfile': videoProfile(maxBitrate),
                'AutoOpenLiveStream': false,
                // The track indexes only count when their version is named.
                'MediaSourceId': ?mediaSourceId,
                'AudioStreamIndex': ?audioIndex,
                // -1 is none. Left out, the server may pick a picture
                // subtitle by itself and convert the film to burn it in.
                'SubtitleStreamIndex': burnIn ?? -1,
                if (mustConvert) ...{'EnableDirectPlay': false, 'EnableDirectStream': false},
              },
              {'userId': jf.userId},
            )
            as Map?;
  } catch (_) {
    if (mustConvert) rethrow;
  }
  final source = (info?['MediaSources'] as List?)?.whereType<Map>().firstOrNull;
  final session = info?['PlaySessionId'] as String?, sourceId = source?['Id'] as String? ?? mediaSourceId;
  final streams = (source?['MediaStreams'] as List? ?? const []).whereType<Map>().toList();
  final converted = source?['TranscodingUrl'];
  // Only a path on this server: the sign-in header must never go elsewhere.
  if (converted is String && RegExp(r'^/[^/\\]').hasMatch(converted)) {
    return (
      url: '${jf.server}$converted',
      direct: false,
      playSessionId: session,
      mediaSourceId: sourceId,
      streams: streams,
      audioIndex: audioIndex ?? source?['DefaultAudioStreamIndex'] as int?,
    );
  }
  if (mustConvert) throw StateError('The server offered no converted version.');
  final url = Uri.parse(
    '${jf.server}/Videos/$itemId/stream',
  ).replace(queryParameters: {'static': 'true', 'mediaSourceId': ?sourceId, 'PlaySessionId': ?session});
  return (url: '$url', direct: true, playSessionId: session, mediaSourceId: sourceId, streams: streams, audioIndex: null);
}

// Subtitles -------------------------------------------------------------------

/// A subtitle to add beside the video: a file here, or [index] on the server.
typedef SideSubtitle = ({int? index, String? path, String? language, String? title, bool forced, bool isDefault});

/// The text subtitles the stream does not carry: files beside an original,
/// every one for a converted version.
List<SideSubtitle> serverSubtitles(VideoStream v) => [
  for (final s in v.streams)
    if (s['Type'] == 'Subtitle' && s['IsTextSubtitleStream'] == true && s['Index'] is int && (!v.direct || s['IsExternal'] == true))
      (
        index: s['Index'] as int,
        path: null,
        language: s['Language'] as String?,
        title: (s['Title'] ?? s['DisplayTitle']) as String?,
        forced: s['IsForced'] == true,
        isDefault: s['IsDefault'] == true,
      ),
];

/// Picture subtitles, which a converted version only has burned in.
List<Map> pictureSubtitles(VideoStream v) =>
    v.direct ? const [] : v.streams.where((s) => s['Type'] == 'Subtitle' && s['IsTextSubtitleStream'] != true && s['Index'] is int).toList();

/// Which one to show, by the rule mpv is given for those inside a file: the
/// system's language, else a forced one for the audio's language, else none.
/// [languages] is language.dart's mpvLanguages.
SideSubtitle? subtitleToShow(List<SideSubtitle> subs, String languages, String? audioLanguage) {
  final mine = languages.split(',').where((l) => l.isNotEmpty).toSet();
  final own = subs.where((s) => mine.contains(s.language?.toLowerCase().split('-').first) && !s.forced);
  return own.where((s) => s.isDefault).firstOrNull ??
      own.firstOrNull ??
      subs.where((s) => s.forced && s.language != null && s.language == audioLanguage).firstOrNull;
}

// Thumbnails ------------------------------------------------------------------

/// A set of seek bar pictures: tiles of [cols] by [rows], one every [everyMs].
typedef Thumbnails = ({int width, int height, int cols, int rows, int count, int everyMs});

/// The smallest set at least [minWidth] wide, else the widest, out of the
/// item's `Trickplay` (version, then width). Null when there is none.
Thumbnails? thumbnailsOf(Object? trickplay, String? mediaSourceId, num minWidth) {
  if (trickplay is! Map) return null;
  final sizes = trickplay[mediaSourceId] ?? (mediaSourceId == null ? trickplay.values.firstOrNull : null);
  if (sizes is! Map) return null;
  int n(Map m, String k) => m[k] is num ? (m[k] as num).toInt() : 0;
  final all = [
    for (final m in sizes.values.whereType<Map>())
      (
        width: n(m, 'Width'),
        height: n(m, 'Height'),
        cols: n(m, 'TileWidth'),
        rows: n(m, 'TileHeight'),
        count: n(m, 'ThumbnailCount'),
        everyMs: n(m, 'Interval'),
      ),
  ].where((t) => t.width > 0 && t.height > 0 && t.cols > 0 && t.rows > 0 && t.count > 0 && t.everyMs > 0).toList()..sort((a, b) => a.width - b.width);
  return all.where((t) => t.width >= minWidth).firstOrNull ?? all.lastOrNull;
}

/// Where the picture for [sec] is: which tile, and the column and row in it.
({int tile, int col, int row}) thumbnailAt(Thumbnails t, double sec) {
  final i = (sec * 1000 ~/ t.everyMs).clamp(0, t.count - 1), per = t.cols * t.rows;
  return (tile: i ~/ per, col: i % per % t.cols, row: i % per ~/ t.cols);
}
