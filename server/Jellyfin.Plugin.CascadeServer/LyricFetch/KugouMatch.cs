using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>
/// Finding a song on Kugou: which searches to try, and which of the answers are the song.
/// Its search answers nothing at random for a song it has, and always answers something for
/// one it does not. The same rules as the desktop's src/core/kugou.ts, tested on the same
/// shared/fixtures/lyric-sources.json. Pure, no Jellyfin types, so the unit tests compile it.
/// </summary>
public static partial class KugouMatch
{
    /// <summary>How far a candidate's length may be from the song's.</summary>
    private const int MaxLengthDiffMs = 5000;

    /// <summary>
    /// A title as other catalogs write it: no "- 2011 Remaster", "(feat. X)" or "[Deluxe]",
    /// but a live, acoustic or remix version stays named as one.
    /// </summary>
    public static string SearchTitle(string title)
    {
        string Drop(Match m) => ExtraRegex().IsMatch(m.Groups[1].Value.Trim()) ? string.Empty : m.Value;
        var result = FeatRegex().Replace(TailRegex().Replace(BracketsRegex().Replace(title, Drop), Drop, 1), string.Empty).Trim();
        return result.Length > 0 ? result : title.Trim();
    }

    /// <summary>
    /// The artist to look a song up by: the album's, but the song's own on a compilation,
    /// since no catalog files a song under "Various Artists".
    /// </summary>
    public static string LookupArtist(string? albumArtist, string? artist)
    {
        var album = (albumArtist ?? string.Empty).Trim();
        return album.Length > 0 && !(!string.IsNullOrEmpty(artist) && VariousRegex().IsMatch(album)) ? album : artist ?? string.Empty;
    }

    /// <summary>
    /// The searches to try, in order, until one gives lyrics. The first is asked twice for the
    /// empty answers; the title alone finds songs filed under another spelling of the artist.
    /// </summary>
    public static IReadOnlyList<string> Searches(string title, string artist)
    {
        var shortTitle = SearchTitle(title);
        string[] all = artist.Length > 0
            ? [$"{artist} - {title}", $"{artist} - {title}", $"{artist} - {shortTitle}", shortTitle]
            : [title, title, shortTitle];
        return all.Where((q, i) => i < 2 || !all.Take(i).Contains(q)).ToList();
    }

    /// <summary>
    /// The candidates that can be this song, nearest length first (in Kugou's own order where
    /// equal): the length fits, and of title and artist at least one matches and neither is
    /// somebody else's.
    /// </summary>
    public static IReadOnlyList<(string Id, string AccessKey)> Matches(JsonElement candidates, string title, string artist, int durationMs)
    {
        if (candidates.ValueKind != JsonValueKind.Array) return [];
        var fits = new List<(double Off, string Id, string AccessKey)>();
        foreach (var c in candidates.EnumerateArray())
        {
            var id = Text(c, "id");
            var key = Text(c, "accesskey");
            if (id.Length == 0 || key.Length == 0) continue;
            var length = c.TryGetProperty("duration", out var d) && d.ValueKind == JsonValueKind.Number ? d.GetDouble() : 0;
            var off = durationMs > 0 && length > 0 ? Math.Abs(length - durationMs) : 0;
            if (off > MaxLengthDiffMs || !SameSong(title, artist, Text(c, "song"), Text(c, "singer"), out _)) continue;
            // To the second: finer than that says nothing about which sync is better.
            fits.Add((Math.Round(off / 1000, MidpointRounding.AwayFromZero), id, key));
        }

        return fits.OrderBy(f => f.Off).Select(f => (f.Id, f.AccessKey)).ToList();
    }

    /// <summary>
    /// Whether a found title and artist are this song's: at least one matches and neither is
    /// somebody else's. <paramref name="exact"/>: the titles are the same, not one inside the other.
    /// </summary>
    internal static bool SameSong(string title, string artist, string foundTitle, string foundArtist, out bool exact)
    {
        string want = Plain(SearchTitle(title)), found = Plain(SearchTitle(foundTitle));
        exact = want == found;
        bool?[] same = [SameName(want, found), SameName(Plain(artist), Plain(foundArtist))];
        return !same.Contains(false) && same.Contains(true);
    }

    /// <summary>A string or number property as text; empty when missing.</summary>
    internal static string Text(JsonElement e, string name)
        => e.ValueKind == JsonValueKind.Object && e.TryGetProperty(name, out var v)
            ? v.ValueKind == JsonValueKind.String ? v.GetString()! : v.ValueKind == JsonValueKind.Number ? v.GetRawText() : string.Empty
            : string.Empty;

    /// <summary>Whether two names are the same thing: null when they cannot be compared (another script, or simplified against traditional Chinese).</summary>
    internal static bool? SameName(string a, string b)
    {
        if (a.Length == 0 || b.Length == 0) return null;
        if ($" {a} ".Contains($" {b} ", StringComparison.Ordinal) || $" {b} ".Contains($" {a} ", StringComparison.Ordinal)
            || a.Replace(" ", string.Empty, StringComparison.Ordinal) == b.Replace(" ", string.Empty, StringComparison.Ordinal)) return true;
        return LatinRegex().IsMatch(a) && LatinRegex().IsMatch(b) ? false : null;
    }

    /// <summary>Lower case, without accents or punctuation.</summary>
    internal static string Plain(string s)
    {
        var bare = string.Concat(s.Normalize(NormalizationForm.FormKD).Where(c => CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark));
        return NotNameRegex().Replace(bare.ToLowerInvariant(), " ").Trim();
    }

    [GeneratedRegex(@"^(?:feat\b|ft\b|featuring\b|with\b|from\b|bonus\b|deluxe\b|explicit\b|clean\b|album version|single version|original mix|mono\b|stereo\b)|\bremaster(?:ed)?\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex ExtraRegex();

    [GeneratedRegex(@"\s*[(\[]([^()\[\]]*)[)\]]")]
    private static partial Regex BracketsRegex();

    [GeneratedRegex(@"\s+-\s+([^-]+)$")]
    private static partial Regex TailRegex();

    [GeneratedRegex(@"\s+(?:feat\.?|ft\.)\s+.*$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex FeatRegex();

    [GeneratedRegex(@"^(?:various(?: artists?)?|va|v\.a\.)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex VariousRegex();

    [GeneratedRegex(@"[^\p{L}\p{N}]+")]
    private static partial Regex NotNameRegex();

    [GeneratedRegex("^[a-z0-9 ]+$")]
    private static partial Regex LatinRegex();
}
