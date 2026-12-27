using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using Jellyfin.Plugin.CascadeServer.LyricFormat;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>One file in AMLL's index, its names ready to compare. <c>By</c> is its submitter's GitHub login, when it has one, and <c>Shown</c> its names as written.</summary>
public record AmllEntry(string File, string? By, IReadOnlyList<string> Titles, IReadOnlyList<string> Artists, IReadOnlyList<string> Albums, IReadOnlyList<string> Isrcs, AmllFound Shown);

/// <summary>A search result for the app: the file and its names, every spelling of them.</summary>
public record AmllFound(
    [property: JsonPropertyName("file")] string File,
    [property: JsonPropertyName("title")] string Title,
    [property: JsonPropertyName("artist")] string Artist,
    [property: JsonPropertyName("album")] string? Album,
    [property: JsonPropertyName("titles")] IReadOnlyList<string> Titles,
    [property: JsonPropertyName("artists")] IReadOnlyList<string> Artists);

/// <summary>An AMLL answer for the app: the file, who submitted it, and its TTML.</summary>
public record AmllLyrics([property: JsonPropertyName("file")] string File, [property: JsonPropertyName("by")] string? By, [property: JsonPropertyName("ttml")] string Ttml);

/// <summary>
/// Reads the index of AMLL's lyric database and finds a song in it. Pure, no Jellyfin types, so
/// the unit tests compile it.
/// </summary>
public static partial class AmllPick
{
    /// <summary>How far past the end of the file a sheet may run, in seconds.</summary>
    private const double EndToleranceSec = 1.5;

    /// <summary>Whether a name is one of the index's files, and nothing that leads elsewhere.</summary>
    public static bool IsFile(string? name) => name is not null && FileRegex().IsMatch(name);

    /// <summary>The entries of raw-lyrics-index.jsonl, in its order, oldest first. Lines it cannot read are skipped.</summary>
    public static List<AmllEntry> Read(string jsonl)
    {
        var all = new List<AmllEntry>();
        foreach (var line in jsonl.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries))
        {
            try
            {
                using var doc = JsonDocument.Parse(line);
                var file = KugouMatch.Text(doc.RootElement, "rawLyricFile");
                if (!FileRegex().IsMatch(file)) continue;
                var meta = doc.RootElement.GetProperty("metadata").EnumerateArray().ToLookup(m => m[0].GetString()!, m => m[1].EnumerateArray().Select(v => v.GetString() ?? string.Empty).ToList());
                List<string> Of(string key) => meta[key].SelectMany(v => v).ToList();
                List<string> titles = Of("musicName"), artists = Of("artists");
                all.Add(new(
                    file,
                    Of("ttmlAuthorGithubLogin").FirstOrDefault(l => LoginRegex().IsMatch(l)),
                    titles.Select(Title).ToList(),
                    artists.Select(KugouMatch.Plain).ToList(),
                    Of("album").Select(Album).ToList(),
                    Of("isrc").Select(i => i.Trim().ToUpperInvariant()).ToList(),
                    new(file, titles.FirstOrDefault() ?? string.Empty, artists.FirstOrDefault() ?? string.Empty, Of("album").FirstOrDefault(), titles, artists)));
            }
            catch (Exception ex) when (ex is JsonException or InvalidOperationException or KeyNotFoundException or IndexOutOfRangeException)
            {
            }
        }

        return all;
    }

    /// <summary>
    /// The newest file for this song: by the recording's ISRC, or else the very same title and
    /// album by the same artist. The files do not say how long the song is, so a title and an
    /// artist alone would let another version through. <c>ByIsrc</c> says which it was.
    /// </summary>
    public static (AmllEntry Entry, bool ByIsrc)? Pick(IReadOnlyList<AmllEntry> index, string title, string artist, string album, string? isrc)
    {
        if (isrc is not null && index.LastOrDefault(e => e.Isrcs.Contains(isrc)) is { } same) return (same, true);
        string wantTitle = Title(title), wantArtist = KugouMatch.Plain(artist), wantAlbum = Album(album);
        if (wantTitle.Length == 0 || wantArtist.Length == 0 || wantAlbum.Length == 0) return null;
        return index.LastOrDefault(e => e.Titles.Contains(wantTitle) && e.Albums.Contains(wantAlbum) && e.Artists.Any(a => KugouMatch.SameName(wantArtist, a) == true)) is { } found
            ? (found, false)
            : null;
    }

    /// <summary>
    /// The files for a song looked for by hand, newest first and at most <paramref name="max"/>:
    /// by its title and artist, or by words typed that hold both a title and one of its artists,
    /// or are the title.
    /// </summary>
    public static List<AmllFound> Search(IReadOnlyList<AmllEntry> index, string title, string artist, string? typed, int max)
    {
        string wantTitle = Title(title), wantArtist = KugouMatch.Plain(artist), words = KugouMatch.Plain(typed ?? string.Empty), close = words.Replace(" ", string.Empty, StringComparison.Ordinal);
        bool Hit(AmllEntry e) => typed is null
            ? e.Titles.Contains(wantTitle) && e.Artists.Any(a => KugouMatch.SameName(wantArtist, a) != false)
            : close.Length > 0 && e.Titles.Any(t => t.Length > 0 && (t == close || (close.Contains(t, StringComparison.Ordinal) && e.Artists.Any(a => a.Length > 0 && $" {words} ".Contains($" {a} ", StringComparison.Ordinal)))));
        return index.Reverse().Where(Hit).Take(max).Select(e => e.Shown).ToList();
    }

    /// <summary>
    /// Whether a sheet can be for a file this long: it must not run past the end, and one found
    /// by its names must not stop before the middle, as a sheet for a TV cut would.
    /// </summary>
    public static bool FitsLength(string ttml, int seconds, bool byIsrc)
    {
        if (seconds <= 0) return true;
        if (TtmlLyrics.Time(BodyRegex().Match(ttml).Groups[1].Value) is not { } end || end <= 0) return byIsrc;
        return end <= seconds + EndToleranceSec && (byIsrc || end >= seconds / 2.0);
    }

    // Compared with no spaces: catalogs disagree on them around Chinese and Japanese.
    private static string Title(string s) => KugouMatch.Plain(KugouMatch.SearchTitle(s)).Replace(" ", string.Empty, StringComparison.Ordinal);

    private static string Album(string s) => Title(SingleRegex().Replace(s, string.Empty));

    [GeneratedRegex(@"^[\w,-]+\.ttml$", RegexOptions.ECMAScript)]
    private static partial Regex FileRegex();

    [GeneratedRegex("^[A-Za-z0-9-]{1,39}$")]
    private static partial Regex LoginRegex();

    [GeneratedRegex("<body[^>]*\\sdur=\"([^\"]*)\"")]
    private static partial Regex BodyRegex();

    [GeneratedRegex(@"\s+-\s+(?:Single|EP)$", RegexOptions.IgnoreCase)]
    private static partial Regex SingleRegex();
}
