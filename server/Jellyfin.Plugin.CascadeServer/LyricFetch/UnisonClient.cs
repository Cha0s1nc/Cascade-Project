using System;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>
/// Asks Unison (unison.betterlyrics.org), Better Lyrics' community lyrics, for a song: public,
/// no key. Its answer goes to the app as it came, and the app shows the credit it asks for
/// (Unison and the submitter, both linked), so only an app that asks for it gets one.
/// </summary>
public class UnisonClient
{
    private readonly ILogger _logger;

    /// <summary>Initialises a new instance of <see cref="UnisonClient"/>.</summary>
    public UnisonClient(ILogger logger)
    {
        _logger = logger;
    }

    /// <summary>
    /// The raw answer when it holds word-timed lyrics. <c>Asked</c> is false when Unison could
    /// not be reached, so a miss is only remembered when it said so.
    /// </summary>
    public async Task<(string? RawJson, bool Asked)> FetchAsync(
        HttpClient client, string title, string artist, string album, int duration, string? isrc, CancellationToken ct)
    {
        try
        {
            var url = "https://unison.betterlyrics.org/lyrics"
                    + $"?song={Uri.EscapeDataString(KugouMatch.SearchTitle(title))}&artist={Uri.EscapeDataString(artist)}"
                    + (album.Length > 0 ? $"&album={Uri.EscapeDataString(album)}" : string.Empty)
                    + (duration > 0 ? $"&duration={duration}" : string.Empty)
                    + (isrc is null ? string.Empty : $"&isrc={isrc}");
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.UserAgent.ParseAdd(LrclibClient.UserAgent);
            using var response = await client.SendAsync(request, ct);
            if (!response.IsSuccessStatusCode) return (null, response.StatusCode == HttpStatusCode.NotFound);

            var raw = await response.Content.ReadAsStringAsync(ct);
            using var doc = JsonDocument.Parse(raw);
            return (IsWordTimed(doc.RootElement) ? raw : null, true);
        }
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            _logger.LogDebug(ex, "Unison fetch failed for \"{Title}\"", title);
            return (null, false);
        }
    }

    // A linked_video match is timed to a YouTube video that can be another release.
    private static bool IsWordTimed(JsonElement root)
        => root.TryGetProperty("data", out var d) && d.ValueKind == JsonValueKind.Object
            && Is(d, "syncType", "richsync") && Is(d, "format", "ttml") && !Is(d, "matchedBy", "linked_video");

    private static bool Is(JsonElement e, string name, string value)
        => e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String && v.GetString() == value;
}
