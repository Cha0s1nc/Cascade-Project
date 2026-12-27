using System;
using System.Text.Json;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>
/// Whether an lrcmux answer is Deezer's word times for the song. The same rules as the Flutter
/// app's lrcmux.dart, which reads the lines, tested on the same shared/fixtures/lyric-sources.json.
/// Pure, no Jellyfin types, so the unit tests compile it.
/// </summary>
public static class LrcmuxPick
{
    /// <summary>How far the found track's length may be from the song's, in seconds.</summary>
    private const double MaxDiffSec = 2;

    /// <summary>True for Deezer's word times whose title, artist and length are the song's.</summary>
    public static bool Fits(JsonElement answer, string title, string artist, int seconds)
    {
        if (answer.ValueKind != JsonValueKind.Object
            || !answer.TryGetProperty("track", out var track) || track.ValueKind != JsonValueKind.Object
            || !answer.TryGetProperty("meta", out var meta) || KugouMatch.Text(meta, "level") != "word"
            || !meta.TryGetProperty("source", out var source) || KugouMatch.Text(source, "id") != "deezer"
            || !answer.TryGetProperty("lines", out var lines) || lines.ValueKind != JsonValueKind.Array || lines.GetArrayLength() == 0) return false;
        var length = track.TryGetProperty("duration", out var d) && d.ValueKind == JsonValueKind.Number ? d.GetDouble() : 0;
        return (seconds <= 0 || length <= 0 || Math.Abs(length - seconds) <= MaxDiffSec)
            && KugouMatch.SameSong(title, artist, KugouMatch.Text(track, "title"), KugouMatch.Text(track, "artist"), out _);
    }
}
