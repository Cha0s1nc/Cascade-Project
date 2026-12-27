using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>A karaoke from Karaoke Mugen: its page's id, its file and that file's timed lines, who made it, and the languages it is sung in.</summary>
public record MugenLyrics(
    [property: JsonPropertyName("kid")] string Kid,
    [property: JsonPropertyName("file")] string File,
    [property: JsonPropertyName("authors")] IReadOnlyList<string> Authors,
    [property: JsonPropertyName("langs")] IReadOnlyList<string> Langs,
    [property: JsonPropertyName("ass")] string Ass);

/// <summary>
/// Which of Karaoke Mugen's search results is the song, and whether its file is romanized. The
/// same rules as the Flutter app's karaoke_mugen.dart, which says why and reads the lines, tested
/// on the same shared/fixtures/lyric-sources.json. Pure, no Jellyfin types, so the unit tests
/// compile it.
/// </summary>
public static partial class MugenPick
{
    /// <summary>How far a karaoke's length may be from the song's, in seconds.</summary>
    private const double MaxDiffSec = 2;

    private static readonly HashSet<string> Unclear = ["kara moe", "bakaclub", "enseeiht japan7", "ultrastar songs", "ultrastarsongs", "yt2ass"];
    private static readonly HashSet<string> OtherVersions = ["off vocal", "alternative", "acoustic", "metal"];
    private static readonly HashSet<string> OtherScripts = ["jpn", "kor", "chi", "yue", "rus", "ukr", "ara", "heb", "gre", "tha", "hin"];

    /// <summary>The words to search for: bare, since a quote or a leading minus means something there.</summary>
    public static string Query(string title, string artist)
        => NotWordRegex().Replace($"{KugouMatch.SearchTitle(title)} {artist}", " ").Trim();

    /// <summary>The karaoke of this song, without its file's contents, or null.</summary>
    public static MugenLyrics? Pick(JsonElement answer, string title, string artist, int seconds)
    {
        if (seconds <= 0 || answer.ValueKind != JsonValueKind.Object || !answer.TryGetProperty("content", out var found) || found.ValueKind != JsonValueKind.Array) return null;
        answer.TryGetProperty("i18n", out var i18n);
        string want = KugouMatch.Plain(KugouMatch.SearchTitle(title)), singer = KugouMatch.Plain(artist);
        (bool Exact, double Off, MugenLyrics Hit)? best = null;
        foreach (var k in found.EnumerateArray())
        {
            if (KugouMatch.Text(k, "repository") != "kara.moe" || !k.TryGetProperty("duration", out var d) || d.ValueKind != JsonValueKind.Number) continue;
            var off = Math.Abs(d.GetDouble() - seconds);
            var authors = Names(k, "authors");
            var infos = Items(k, "lyrics_infos").ToList();
            var info = infos.FirstOrDefault(l => l.ValueKind == JsonValueKind.Object && l.TryGetProperty("default", out var def) && def.ValueKind == JsonValueKind.True);
            if (info.ValueKind != JsonValueKind.Object) info = infos.FirstOrDefault();
            string kid = KugouMatch.Text(k, "kid"), file = KugouMatch.Text(info, "filename");
            if (off > MaxDiffSec || !KidRegex().IsMatch(kid) || !FileRegex().IsMatch(file) || authors.Count == 0) continue;
            if (authors.Concat(Names(k, "groups")).Any(n => Unclear.Contains(KugouMatch.Plain(n)))) continue;
            var versions = Names(k, "versions").Select(KugouMatch.Plain).ToList();
            if (versions.Any(v => OtherVersions.Contains(v) && !$" {KugouMatch.Plain(title)} ".Contains($" {v} ", StringComparison.Ordinal))) continue;

            var titles = Values(k, "titles").Concat(Strings(Items(k, "titles_aliases"))).Select(t => KugouMatch.Plain(KugouMatch.SearchTitle(t))).ToList();
            var exact = titles.Any(t => t.Replace(" ", string.Empty, StringComparison.Ordinal) == want.Replace(" ", string.Empty, StringComparison.Ordinal));
            if (!exact && !titles.Any(t => KugouMatch.SameName(want, t) == true)) continue;
            // The singer under every spelling it knows, whichever way round the family name goes.
            var sung = Items(k, "singers").Concat(Items(k, "singergroups"))
                .SelectMany(t => Values(i18n, KugouMatch.Text(t, "tid")).Prepend(KugouMatch.Text(t, "name")))
                .Select(n => SameSinger(singer, KugouMatch.Plain(n))).ToList();
            if (!sung.Contains(true) && (sung.Contains(false) || !exact || versions.Contains("cover"))) continue;
            if (best is not { } b || (exact && !b.Exact) || (exact == b.Exact && off < b.Off))
                best = (exact, off, new(kid, file, authors, Names(k, "langs"), string.Empty));
        }

        return best?.Hit;
    }

    /// <summary>
    /// The timed lines of an .ass karaoke, without the effects made from them, which are most of
    /// the file: the <c>Comment</c> lines marked karaoke, or the shown ones where there are none.
    /// Empty when nothing is timed.
    /// </summary>
    public static string Source(string ass)
    {
        var timed = ass.Split('\n').Select(l => l.Trim()).Where(l => TimedRegex().IsMatch(l)).ToList();
        var source = timed.Where(l => Effect(l) == "karaoke").ToList();
        return string.Join('\n', source.Count > 0 ? source : timed.Where(l => l.StartsWith("Dialogue:", StringComparison.Ordinal) && Effect(l).Length == 0));
    }

    /// <summary>Whether a song in another script is written in Latin letters here (romaji).</summary>
    public static bool Romanized(string source, IReadOnlyList<string> langs)
    {
        if (!langs.Any(OtherScripts.Contains)) return false;
        var lines = source.Split('\n').Select(l => TagRegex().Replace(l.Split(',', 10)[^1], string.Empty)).Where(t => t.Trim().Length > 0).ToList();
        return lines.Count(t => OtherScriptRegex().IsMatch(t)) * 4 < lines.Count;
    }

    private static string Effect(string line) => line.Split(',', 10) is { Length: 10 } f ? f[8].Trim().ToLowerInvariant() : "?";

    private static bool? SameSinger(string a, string b)
        => KugouMatch.SameName(a, b) is { } same ? same || a.Split(' ').Order(StringComparer.Ordinal).SequenceEqual(b.Split(' ').Order(StringComparer.Ordinal)) : null;

    private static IEnumerable<JsonElement> Items(JsonElement e, string name)
        => e.ValueKind == JsonValueKind.Object && e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Array ? v.EnumerateArray().ToList() : [];

    private static IEnumerable<string> Values(JsonElement e, string name)
        => e.ValueKind == JsonValueKind.Object && e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Object ? Strings(v.EnumerateObject().Select(p => p.Value)) : [];

    private static List<string> Strings(IEnumerable<JsonElement> all)
        => all.Where(v => v.ValueKind == JsonValueKind.String).Select(v => v.GetString()!).ToList();

    private static List<string> Names(JsonElement k, string type)
        => Items(k, type).Select(t => KugouMatch.Text(t, "name").Trim()).Where(n => n.Length > 0).ToList();

    [GeneratedRegex("^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$")]
    private static partial Regex KidRegex();

    [GeneratedRegex(@"^[A-Za-z0-9_-]+\.ass$")]
    private static partial Regex FileRegex();

    [GeneratedRegex(@"[^\p{L}\p{M}\p{N}']+")]
    private static partial Regex NotWordRegex();

    [GeneratedRegex(@"^(?:Comment|Dialogue):.*\{[^}]*\\[kK][fo]?\d")]
    private static partial Regex TimedRegex();

    [GeneratedRegex(@"\{[^}]*\}")]
    private static partial Regex TagRegex();

    // Any letter outside the Latin blocks.
    [GeneratedRegex(@"[\p{L}-[\u0000-\u024F\u1E00-\u1EFF]]")]
    private static partial Regex OtherScriptRegex();
}
