using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>
/// Fetches word-level karaoke lyrics from Kugou (KRC format) and converts them to Enhanced
/// LRC. Shared by the scheduled download task and the on-demand status recheck endpoint.
/// </summary>
public partial class KugouLyricsClient
{
    private static readonly byte[] KrcKey =
        [0x40, 0x47, 0x61, 0x77, 0x5E, 0x32, 0x74, 0x47, 0x51, 0x36, 0x31, 0x2D, 0xCE, 0xD2, 0x6E, 0x69];

    private readonly ILogger _logger;

    /// <summary>Initialises a new instance of <see cref="KugouLyricsClient"/>.</summary>
    public KugouLyricsClient(ILogger logger)
    {
        _logger = logger;
    }

    /// <summary>
    /// Maximum number of candidates downloaded per song. Kugou often lists a mix of karaoke
    /// (KRC) and plain-LRC-only entries, so a candidate without word-level content is skipped.
    /// </summary>
    private const int MaxCandidatesToTry = 5;

    /// <summary>
    /// Searches Kugou for a track and returns Enhanced LRC karaoke lyrics, or <c>null</c> if
    /// unavailable. Which searches, and which answers are this song: <see cref="KugouMatch"/>.
    /// </summary>
    public async Task<string?> FetchKaraokeAsync(
        HttpClient client, string title, string artist, int durationMs, CancellationToken ct)
    {
        try
        {
            var tried = new HashSet<string>();
            string? answered = null;   // a search that had candidates is not repeated
            foreach (var keyword in KugouMatch.Searches(title, artist))
            {
                if (keyword == answered) continue;
                using var found = await GetJsonAsync(
                    client,
                    "http://lyrics.kugou.com/search?ver=1&man=yes&client=pc"
                        + $"&keyword={Uri.EscapeDataString(keyword)}&duration={durationMs}",
                    title, ct);
                if (found is null || !found.RootElement.TryGetProperty("candidates", out var candidates)
                    || candidates.ValueKind != JsonValueKind.Array || candidates.GetArrayLength() == 0) continue;
                answered = keyword;

                foreach (var (id, accessKey) in KugouMatch.Matches(candidates, title, artist, durationMs))
                {
                    if (tried.Count >= MaxCandidatesToTry) break;
                    if (!tried.Add(id)) continue;
                    using var download = await GetJsonAsync(
                        client,
                        "http://lyrics.kugou.com/download?ver=1&client=pc"
                            + $"&id={Uri.EscapeDataString(id)}&accesskey={Uri.EscapeDataString(accessKey)}&fmt=krc&charset=utf8",
                        title, ct);
                    var content = download is not null && download.RootElement.TryGetProperty("content", out var c) && c.ValueKind == JsonValueKind.String
                        ? c.GetString() : null;
                    if (string.IsNullOrWhiteSpace(content)) continue;

                    var enhanced = KrcToEnhancedLrc(await DecryptAsync(content, ct));
                    if (!string.IsNullOrWhiteSpace(enhanced)) return enhanced;
                }
            }

            _logger.LogInformation(
                "Kugou has no karaoke lyrics for \"{Title}\" by {Artist} ({Count} candidate(s) tried)", title, artist, tried.Count);
            return null;
        }
        // An HttpClient timeout is also an OperationCanceledException; only a cancelled ct
        // should escape, or one slow request aborts the whole scheduled task.
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            _logger.LogWarning(ex, "Kugou fetch failed for \"{Title}\"", title);
            return null;
        }
    }

    private async Task<JsonDocument?> GetJsonAsync(HttpClient client, string url, string title, CancellationToken ct)
    {
        using var response = await client.GetAsync(url, ct);
        if (!response.IsSuccessStatusCode)
        {
            _logger.LogInformation("Kugou answered HTTP {Status} for \"{Title}\"", response.StatusCode, title);
            return null;
        }

        await using var stream = await response.Content.ReadAsStreamAsync(ct);
        return await JsonDocument.ParseAsync(stream, cancellationToken: ct);
    }

    /// <summary>A KRC download: skip the 4-byte 'krc1' magic, XOR with the fixed key, zlib inflate.</summary>
    private static async Task<string> DecryptAsync(string base64, CancellationToken ct)
    {
        var bytes = Convert.FromBase64String(base64)[4..];
        for (var i = 0; i < bytes.Length; i++) bytes[i] ^= KrcKey[i % 16];
        using var ms = new MemoryStream(bytes);
        using var zlib = new ZLibStream(ms, CompressionMode.Decompress);
        using var reader = new StreamReader(zlib, Encoding.UTF8);
        return await reader.ReadToEndAsync(ct);
    }

    /// <summary>
    /// Converts decrypted KRC text to Enhanced LRC format.
    /// KRC line: [lineStartMs,lineDurMs]&lt;wordOffsetMs,wordDurMs,0&gt;text...
    /// Enhanced LRC line: [mm:ss.xx]&lt;mm:ss.xx&gt;word1 &lt;mm:ss.xx&gt;word2
    /// </summary>
    private static string KrcToEnhancedLrc(string krcText)
    {
        var lineRegex = LineRegex();
        var wordRegex = WordRegex();
        var sb = new StringBuilder();

        foreach (var rawLine in krcText.Split('\n'))
        {
            var line = rawLine.Trim();
            var lm = lineRegex.Match(line);
            if (!lm.Success) continue;   // skip [ti:], [ar:], [offset:] etc.

            var lineStartMs = long.Parse(lm.Groups[1].Value);
            var content     = lm.Groups[3].Value;

            var wordParts = new StringBuilder();
            var hasWords  = false;

            foreach (Match wm in wordRegex.Matches(content))
            {
                var wordText = wm.Groups[3].Value;
                if (string.IsNullOrEmpty(wordText)) continue;

                var wOffMs     = long.Parse(wm.Groups[1].Value);
                var wordStartMs = lineStartMs + wOffMs;
                wordParts.Append($"<{MsToLrc(wordStartMs)}>{wordText}");
                hasWords = true;
            }

            if (!hasWords) continue;

            sb.AppendLine($"[{MsToLrc(lineStartMs)}]{wordParts.ToString().TrimStart()}");
        }

        return sb.ToString().TrimEnd();
    }

    private static string MsToLrc(long ms)
    {
        var cs = (ms + 5) / 10;
        return $"{cs / 6000:D2}:{cs / 100 % 60:D2}.{cs % 100:D2}";
    }

    [GeneratedRegex(@"^\[(\d+),(\d+)\](.*)$")]
    private static partial Regex LineRegex();

    [GeneratedRegex(@"<(\d+),(\d+),\d+>([^<]*)")]
    private static partial Regex WordRegex();
}
