using System;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Jellyfin.Plugin.CascadeServer.LyricFormat;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>Fetches line-synced and plain lyrics from LRCLIB, and word times where it has them.</summary>
public class LrclibClient
{
    // LRCLIB asks callers to identify themselves rather than spoof a browser. Kugou keeps
    // the browser-ish UA set on the shared HttpClient.
    internal const string UserAgent = "CascadeServer/2.0.0 (https://github.com/Cha0s1nc/Cascade-Project)";

    private readonly ILogger _logger;

    /// <summary>Initialises a new instance of <see cref="LrclibClient"/>.</summary>
    public LrclibClient(ILogger logger)
    {
        _logger = logger;
    }

    /// <summary>Queries LRCLIB and returns its synced and plain lyrics and its word-timed ones as Enhanced LRC, any of which may be <c>null</c>.</summary>
    public async Task<(string? Synced, string? Plain, string? Karaoke)> FetchAsync(
        HttpClient client, string title, string artist, string album, int duration, CancellationToken ct)
    {
        try
        {
            var url = "https://lrclib.net/api/get"
                    + $"?track_name={Uri.EscapeDataString(title)}"
                    + $"&artist_name={Uri.EscapeDataString(artist)}"
                    + (album.Length > 0 ? $"&album_name={Uri.EscapeDataString(album)}" : string.Empty)
                    + (duration > 0    ? $"&duration={duration}"                       : string.Empty);

            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.UserAgent.ParseAdd(UserAgent);

            using var response = await client.SendAsync(request, ct);
            if (!response.IsSuccessStatusCode) return (null, null, null);

            await using var stream = await response.Content.ReadAsStreamAsync(ct);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: ct);

            var synced = ReadString(doc, "syncedLyrics");
            var timed = ReadString(doc, "lyricsfile") is { } file ? Lyricsfile.Parse(file, synced) : null;
            return (synced, ReadString(doc, "plainLyrics"), timed is null ? null : TtmlLyrics.ToEnhancedLrc(timed));
        }
        // An HttpClient timeout is also an OperationCanceledException; only a cancelled ct
        // should escape, or one slow request aborts the whole scheduled task.
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            _logger.LogDebug(ex, "LRCLIB fetch failed for \"{Title}\"", title);
            return (null, null, null);
        }
    }

    private static string? ReadString(JsonDocument doc, string property)
        => doc.RootElement.TryGetProperty(property, out var el) && el.ValueKind == JsonValueKind.String
            ? el.GetString()
            : null;
}
