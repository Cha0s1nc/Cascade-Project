using System;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>
/// Asks lrcmux (lrcmux.dev) for a song: one free API in front of several lyrics services, no
/// key, 60 requests a minute, and it wants to know who is asking. Asked for Deezer's word times
/// only, so it can be said plainly whose lyrics they are, and only when an administrator turned
/// it on. Its answer goes to the app as it came.
/// </summary>
public class LrcmuxClient
{
    private const string UserAgent = "CascadeServer/1.5.0 (https://cascade.chaosinc.xyz; contact@chaosinc.xyz)";

    private static readonly TimeSpan Spacing = TimeSpan.FromSeconds(1.1);
    private static readonly object Gate = new();
    private static DateTime _next = DateTime.MinValue;

    private readonly ILogger _logger;

    /// <summary>Initialises a new instance of <see cref="LrcmuxClient"/>.</summary>
    public LrcmuxClient(ILogger logger)
    {
        _logger = logger;
    }

    /// <summary>
    /// The raw answer when it is this song's. <c>Asked</c> is false when lrcmux could not be
    /// reached or wants us to wait, so a miss is only remembered when it said so.
    /// </summary>
    public async Task<(string? RawJson, bool Asked)> FetchAsync(
        HttpClient client, string title, string artist, string album, int duration, string? isrc, CancellationToken ct)
    {
        try
        {
            TimeSpan wait;
            lock (Gate)
            {
                var now = DateTime.UtcNow;
                var at = _next > now ? _next : now;
                wait = at - now;
                if (wait > TimeSpan.FromSeconds(8)) return (null, false);
                _next = at + Spacing;
            }

            if (wait > TimeSpan.Zero) await Task.Delay(wait, ct);
            var url = "https://api.lrcmux.dev/get"
                    + $"?title={Uri.EscapeDataString(title)}&artist={Uri.EscapeDataString(artist)}"
                    + (album.Length > 0 ? $"&album={Uri.EscapeDataString(album)}" : string.Empty)
                    + (duration > 0 ? $"&duration={duration}" : string.Empty)
                    + (isrc is null ? string.Empty : $"&isrc={isrc}")
                    + "&sources=deezer&level=word&strict=true&format=json";
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.UserAgent.ParseAdd(UserAgent);
            using var response = await client.SendAsync(request, ct);
            if (response.StatusCode == HttpStatusCode.TooManyRequests)
            {
                lock (Gate) _next = DateTime.UtcNow + (response.Headers.RetryAfter?.Delta ?? TimeSpan.FromMinutes(1));
                return (null, false);
            }

            if (!response.IsSuccessStatusCode) return (null, response.StatusCode == HttpStatusCode.NotFound);
            var raw = await response.Content.ReadAsStringAsync(ct);
            using var doc = JsonDocument.Parse(raw);
            return (LrcmuxPick.Fits(doc.RootElement, title, artist, duration) ? raw : null, true);
        }
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            _logger.LogDebug(ex, "lrcmux fetch failed for \"{Title}\"", title);
            return (null, false);
        }
    }
}
