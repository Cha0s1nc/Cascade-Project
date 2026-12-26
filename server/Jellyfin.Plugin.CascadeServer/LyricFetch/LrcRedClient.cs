using System;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>An answer from lrc.red: the recording, which its page is found by, and its TTML.</summary>
public record LrcRedLyrics([property: JsonPropertyName("isrc")] string Isrc, [property: JsonPropertyName("ttml")] string Ttml);

/// <summary>
/// Asks lrc.red for a song: word-timed TTML, no key, on two conditions, that a request says
/// who is asking and that its data is shown with a link back (the app's part). It does not
/// say where its lyrics come from, and they appear to be Apple Music's, so it is only used
/// when an administrator turned it on.
/// </summary>
public class LrcRedClient
{
    private const string UserAgent = "CascadeServer/1.4.0 (https://cascade.chaosinc.xyz; contact@chaosinc.xyz)";

    private readonly ILogger _logger;

    /// <summary>Initialises a new instance of <see cref="LrcRedClient"/>.</summary>
    public LrcRedClient(ILogger logger)
    {
        _logger = logger;
    }

    /// <summary>
    /// The song's TTML, by the ISRC in the file's tags or else by a search on title, artist and
    /// length. <c>Asked</c> is false when lrc.red could not be reached, so a miss is only
    /// remembered when it said so.
    /// </summary>
    public async Task<(LrcRedLyrics? Found, bool Asked)> FetchAsync(
        HttpClient client, string title, string artist, int duration, string? isrc, CancellationToken ct)
    {
        try
        {
            if (isrc is not null && await GetAsync(client, $"/s/{isrc}.ttml", ct) is { } byTag) return (new(isrc, byTag), true);
            var query = Uri.EscapeDataString($"{KugouMatch.SearchTitle(title)} {artist}".Trim());
            if (await GetAsync(client, $"/search.json?q={query}", ct) is not { } search) return (null, true);
            using var doc = JsonDocument.Parse(search);
            if (LrcRedPick.Pick(doc.RootElement, title, artist, duration) is not { } hit || hit == isrc) return (null, true);
            return (await GetAsync(client, $"/s/{hit}.ttml", ct) is { } ttml ? new(hit, ttml) : null, true);
        }
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            _logger.LogDebug(ex, "lrc.red fetch failed for \"{Title}\"", title);
            return (null, false);
        }
    }

    // Null when it has nothing; anything but an answer or a 404 is thrown, as not asked.
    private static async Task<string?> GetAsync(HttpClient client, string path, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, "https://lrc.red" + path);
        request.Headers.UserAgent.ParseAdd(UserAgent);
        using var response = await client.SendAsync(request, ct);
        if (response.StatusCode == HttpStatusCode.NotFound) return null;
        response.EnsureSuccessStatusCode();
        return await response.Content.ReadAsStringAsync(ct);
    }
}
