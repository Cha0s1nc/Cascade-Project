using System;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>
/// Asks Karaoke Mugen (kara.moe) for a song: karaokes timed by hand, no key, their timing under
/// CC BY-SA 4.0, so its makers' names go to the app with it and the app shows them. One search
/// and one file per song; its API page asks to use it with care.
/// </summary>
public class MugenClient
{
    private const string UserAgent = "CascadeServer/1.5.0 (https://cascade.chaosinc.xyz; contact@chaosinc.xyz)";

    private readonly ILogger _logger;

    /// <summary>Initialises a new instance of <see cref="MugenClient"/>.</summary>
    public MugenClient(ILogger logger)
    {
        _logger = logger;
    }

    /// <summary>
    /// The song's karaoke. <c>Asked</c> is false when it could not be reached, so a miss is only
    /// remembered when it said so.
    /// </summary>
    public async Task<(MugenLyrics? Found, bool Asked)> FetchAsync(HttpClient client, string title, string artist, int duration, CancellationToken ct)
    {
        try
        {
            // ignoreCollections: without it, the search leaves out Western songs.
            var search = await GetAsync(client, $"/api/karas/search?filter={Uri.EscapeDataString(MugenPick.Query(title, artist))}&size=15&ignoreCollections=true", ct);
            if (search is null) return (null, true);
            using var doc = JsonDocument.Parse(search);
            if (MugenPick.Pick(doc.RootElement, title, artist, duration) is not { } hit || await GetAsync(client, "/downloads/lyrics/" + hit.File, ct) is not { } ass) return (null, true);
            var source = MugenPick.Source(ass);
            return (source.Length > 0 ? hit with { Ass = source } : null, true);
        }
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            _logger.LogDebug(ex, "Karaoke Mugen fetch failed for \"{Title}\"", title);
            return (null, false);
        }
    }

    // Null when it has nothing; anything but an answer or a 404 is thrown, as not asked.
    private static async Task<string?> GetAsync(HttpClient client, string path, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, "https://kara.moe" + path);
        request.Headers.UserAgent.ParseAdd(UserAgent);
        using var response = await client.SendAsync(request, ct);
        if (response.StatusCode == HttpStatusCode.NotFound) return null;
        response.EnsureSuccessStatusCode();
        return System.Text.Encoding.UTF8.GetString(await response.Content.ReadAsByteArrayAsync(ct));
    }
}
