// The lyric sources with a switch of their own, worded once for Settings and
// the setup wizard.
import 'package:flutter/foundation.dart';

import 'package:cascade/core/settings.dart';

typedef LyricSwitch = ({String title, String subtitle, bool on, ValueChanged<bool> set});

List<LyricSwitch> lyricSwitches(Settings s) => [
  (
    title: 'Also use lrc.red',
    subtitle:
        'Word by word lyrics for a lot more songs. They come from lrc.red and appear to be Apple Music\'s, without its okay, so this is your call. While it\'s off, nothing is sent there.',
    on: s.lrcRedLyrics,
    set: s.setLrcRedLyrics,
  ),
  (
    title: 'Also use lrcmux',
    subtitle:
        'Word by word lyrics from Deezer, reached through lrcmux and without Deezer\'s okay, so this is your call too. While it\'s off, nothing is sent there.',
    on: s.lrcmuxLyrics,
    set: s.setLrcmuxLyrics,
  ),
];
