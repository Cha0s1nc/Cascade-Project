using System;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>
/// Which of lrc.red's search hits is the song. The same rules as the Flutter app's
/// lyric_sources.dart, tested on the same shared/fixtures/lyric-sources.json. Pure, no
/// Jellyfin types, so the unit tests compile it.
/// </summary>
public static partial class LrcRedPick
{
    /// <summary>How far a hit's length may be from the song's, in seconds.</summary>
    private const double MaxDiffSec = 2;

    /// <summary>The ISRC of the hit whose title, artist and length fit, the exact title first, then the nearest length.</summary>
    public static string? Pick(JsonElement answer, string title, string artist, int seconds)
    {
        if (seconds <= 0 || answer.ValueKind != JsonValueKind.Object || !answer.TryGetProperty("hits", out var hits) || hits.ValueKind != JsonValueKind.Array) return null;
        (bool Exact, double Off, string Isrc)? best = null;
        foreach (var hit in hits.EnumerateArray())
        {
            var isrc = KugouMatch.Text(hit, "isrc");
            if (!IsrcRegex().IsMatch(isrc) || !hit.TryGetProperty("duration", out var d) || d.ValueKind != JsonValueKind.Number) continue;
            var off = Math.Abs(d.GetDouble() - seconds);
            if (off > MaxDiffSec || !KugouMatch.SameSong(title, artist, KugouMatch.Text(hit, "title"), KugouMatch.Text(hit, "artist"), out var exact)) continue;
            if (best is not { } b || (exact && !b.Exact) || (exact == b.Exact && off < b.Off)) best = (exact, off, isrc);
        }

        return best?.Isrc;
    }

    [GeneratedRegex("^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$")]
    private static partial Regex IsrcRegex();
}
