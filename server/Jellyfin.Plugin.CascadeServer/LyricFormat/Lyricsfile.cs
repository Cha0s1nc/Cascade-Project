using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Jellyfin.Plugin.CascadeServer.LyricFormat;

/// <summary>
/// LRCLIB's <c>lyricsfile</c> (Lyricsfile 1.0, a small YAML document), read for the word times
/// its <c>syncedLyrics</c> leaves out. Only the shape LRCLIB writes is read, not YAML at
/// large; anything else gives null and the caller keeps <c>syncedLyrics</c>. The same rules
/// as the desktop's src/core/lyricsfile.ts, tested on the same
/// shared/fixtures/lyric-sources.json. Pure, no Jellyfin types, so the unit tests compile it.
/// </summary>
public static partial class Lyricsfile
{
    /// <summary>How far a line's words may sit from its own line time before they are taken as misplaced (ms).</summary>
    private const double MaxDriftMs = 2000;

    private sealed record Entry(Dictionary<string, string> Fields, List<Dictionary<string, string>> Words);

    /// <summary>
    /// The lines, word-timed where they can be, or null when the document has no usable word
    /// times. LRCLIB's word times look machine-made and go wrong in patches (a whole chorus of
    /// ad-libs landing on one instant): a line like that loses its words and keeps its line
    /// time, from <paramref name="synced"/> where the two sheets have the same lines.
    /// </summary>
    public static List<TtmlLyrics.Line>? Parse(string yaml, string? synced)
    {
        var (version, all) = Read(yaml);
        if (version != "1.0") return null;
        var entries = all.Where(e => Ms(e.Fields, "start_ms") is not null && Text(e.Fields).Trim().Length > 0).ToList();
        var pairs = SyncedLines(synced);
        var paired = pairs.Count == entries.Count && entries.Zip(pairs).All(p => Text(p.First.Fields).Trim() == p.Second.Text);

        var timed = 0;
        var lines = new List<TtmlLyrics.Line>();
        for (var i = 0; i < entries.Count; i++)
        {
            var (fields, raw) = entries[i];
            var text = Text(fields).Trim();
            var end = Ms(fields, "end_ms");
            var next = i + 1 < entries.Count ? Ms(entries[i + 1].Fields, "start_ms") : null;
            var start = paired ? pairs[i].Ms : Ms(fields, "start_ms")!.Value;
            var words = raw.Where(w => Text(w).Trim().Length > 0).Select(w => (Start: Ms(w, "start_ms"), End: Ms(w, "end_ms"), Text: Text(w))).ToList();
            var broken = words.Count == 0 || words.Any(w => w.Start is null)
                || words.Zip(words.Skip(1)).Any(p => p.Second.Start < p.First.Start)
                || (words.Count > 2 && words.Select(w => w.Start).Distinct().Count() <= words.Count / 2.0)
                || Math.Abs(words[0].Start!.Value - start) > MaxDriftMs;
            if (broken)
            {
                lines.Add(new TtmlLyrics.Line([new TtmlLyrics.Syllable(text, start / 1000, start / 1000, false)], [], false, LineTimed: true));
                continue;
            }

            timed++;
            // Words written without their spaces: every one ends a word where the line says so.
            var spaced = string.Concat(words.Select(w => w.Text)).Trim() != text && string.Join(' ', words.Select(w => w.Text.Trim())) == text;
            var lead = words.Select((w, k) =>
            {
                var stop = w.End ?? (k + 1 < words.Count ? words[k + 1].Start : null) ?? end ?? next ?? w.Start!.Value;
                return new TtmlLyrics.Syllable(
                    w.Text.Trim(), w.Start!.Value / 1000, Math.Max(stop, w.Start.Value) / 1000,
                    IsPartOfWord: k < words.Count - 1 && !spaced && !char.IsWhiteSpace(w.Text[^1]));
            }).ToList();
            lines.Add(new TtmlLyrics.Line(lead, [], false));
        }

        return timed > 0 && timed * 2 >= lines.Count ? lines.OrderBy(l => l.Start).ToList() : null;
    }

    private static List<(double Ms, string Text)> SyncedLines(string? lrc)
        => (lrc ?? string.Empty).Split('\n').Select(l => LrcRegex().Match(l.Trim())).Where(m => m.Success && m.Groups[3].Value.Trim().Length > 0)
            .Select(m => (((double.Parse(m.Groups[1].Value, CultureInfo.InvariantCulture) * 60) + double.Parse(m.Groups[2].Value, CultureInfo.InvariantCulture)) * 1000, m.Groups[3].Value.Trim()))
            .ToList();

    private static string Text(Dictionary<string, string> fields) => fields.GetValueOrDefault("text") ?? string.Empty;

    private static double? Ms(Dictionary<string, string> fields, string key)
        => fields.TryGetValue(key, out var v) && NumberRegex().IsMatch(v) ? double.Parse(v, CultureInfo.InvariantCulture) : null;

    private static (string Version, List<Entry> Lines) Read(string yaml)
    {
        string version = string.Empty, section = string.Empty;
        var dash = -1;
        var lines = new List<Entry>();
        Dictionary<string, string>? at = null;
        foreach (var raw in yaml.ReplaceLineEndings("\n").Split('\n'))
        {
            var content = raw.TrimStart();
            if (content.Length == 0 || content[0] == '#') continue;
            var indent = raw.Length - content.Length;
            var item = content.StartsWith("- ", StringComparison.Ordinal);
            if (indent == 0 && content[0] != '-')
            {
                var top = TopRegex().Match(content);
                section = top.Success ? top.Groups[1].Value : string.Empty;
                if (section == "version") version = Scalar(top.Groups[2].Value) ?? string.Empty;
                continue;
            }

            if (section != "lines") continue;
            if (item)
            {
                if (dash < 0) dash = indent;
                at = [];
                if (indent == dash) lines.Add(new Entry(at, []));
                else if (lines.Count > 0) lines[^1].Words.Add(at);
                content = content[2..].TrimStart();
            }

            var m = KeyRegex().Match(content);
            if (!m.Success || at is null) return (string.Empty, []);
            // Back out of the words, a line's own later keys belong to the line.
            if (lines.Count > 0 && indent <= dash + 2 && !item) at = lines[^1].Fields;
            if (Scalar(m.Groups[2].Value) is { } value) at[m.Groups[1].Value] = value;
            else if (m.Groups[1].Value == "text") return (string.Empty, []);
        }

        return (version, lines);
    }

    /// <summary>A one-line YAML scalar, or null for one this does not read.</summary>
    private static string? Scalar(string raw)
    {
        var v = raw.Trim();
        if (v.StartsWith('\'')) return QuotedRegex().IsMatch(v) ? v[1..^1].Replace("''", "'", StringComparison.Ordinal) : null;
        if (v.StartsWith('"'))
        {
            try
            {
                return JsonSerializer.Deserialize<string>(v);
            }
            catch (JsonException)
            {
                return null;
            }
        }

        return v.Length > 0 && "|>&*!%@`[{".Contains(v[0], StringComparison.Ordinal) ? null : v;
    }

    [GeneratedRegex(@"^([\w-]+):(.*)$")]
    private static partial Regex TopRegex();

    [GeneratedRegex(@"^([\w-]+):(?:\s(.*))?$")]
    private static partial Regex KeyRegex();

    [GeneratedRegex("^'(?:[^']|'')*'$")]
    private static partial Regex QuotedRegex();

    [GeneratedRegex(@"^\d+(\.\d+)?$")]
    private static partial Regex NumberRegex();

    [GeneratedRegex(@"^\[(\d+):(\d+(?:\.\d+)?)\](.*)$")]
    private static partial Regex LrcRegex();
}
