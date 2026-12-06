using System;
using System.Linq;
using System.Net.Http;
using System.Net.Mime;
using System.Threading;
using System.Threading.Tasks;
using Jellyfin.Plugin.CascadeServer.LyricFetch;
using MediaBrowser.Controller.Entities.Audio;
using MediaBrowser.Controller.Library;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.CascadeServer.Api;

/// <summary>
/// SpicyLyrics' track search with the server's key, for a person fixing a wrong match by
/// hand in Cascade ("Fix the match") when they have no key of their own. They pick a result
/// and Cascade sends it with their lyrics requests (<c>?spotifyId=</c>), as with a pasted link.
///
/// Open to every signed-in user, like the lyrics route that already spends the key for them:
/// serving the server's own users is the use SpicyLyrics' terms allow. It is tied to a song
/// in this library and returns only which tracks exist, never lyrics, so it is not a proxy
/// onto their catalogue. Shares the key's Retry-After pause with playback.
/// </summary>
[ApiController]
[Route("CascadeServer/SpicyLyrics/Search")]
[Authorize]
[Produces(MediaTypeNames.Application.Json)]
public class SpicyLyricsSearchController : ControllerBase
{
    private readonly ILibraryManager _libraryManager;
    private readonly IHttpClientFactory _httpClientFactory;
    private readonly ILogger<SpicyLyricsSearchController> _logger;

    /// <summary>Initialises a new instance of <see cref="SpicyLyricsSearchController"/>.</summary>
    public SpicyLyricsSearchController(
        ILibraryManager libraryManager, IHttpClientFactory httpClientFactory, ILogger<SpicyLyricsSearchController> logger)
    {
        _libraryManager = libraryManager;
        _httpClientFactory = httpClientFactory;
        _logger = logger;
    }

    /// <summary>Searches for the song's track: by its own tags, or by <paramref name="q"/>.</summary>
    /// <param name="itemId">The song being fixed.</param>
    /// <param name="q">Free text; without it the song's title, artist, album and length are sent.</param>
    /// <response code="200">SpicyLyrics' search answer exactly as received (<c>{Body: {results}}</c>).</response>
    /// <response code="404">No such song, or SpicyLyrics refused the query.</response>
    /// <response code="409">No SpicyLyrics key is set in the plugin's settings.</response>
    /// <response code="503">SpicyLyrics could not be asked (rate limit, outage, network).</response>
    [HttpGet]
    [ProducesResponseType(StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    [ProducesResponseType(StatusCodes.Status409Conflict)]
    [ProducesResponseType(StatusCodes.Status503ServiceUnavailable)]
    public async Task<IActionResult> Get([FromQuery] Guid itemId, [FromQuery] string? q = null)
    {
        if (_libraryManager.GetItemById(itemId) is not Audio audio) return NotFound(Error("not_found", "No such song."));

        var query = SpicyIds.FreeTextQuery(q);
        if (query.Length == 0)
        {
            if (string.IsNullOrWhiteSpace(audio.Name)) return NotFound(Error("invalid_request", "This song has no title to search for."));
            query = SpicyIds.SearchQuery(
                audio.Name,
                audio.Artists?.FirstOrDefault() ?? audio.AlbumArtists?.FirstOrDefault() ?? string.Empty,
                audio.Album ?? string.Empty,
                LyricsFetcher.DurationSec(audio));
        }

        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        using var client = LyricsFetcher.CreateHttpClient(_httpClientFactory);
        var result = await new SpicyLyricsClient(_logger).SearchRawAsync(client, Plugin.Config.SpicyLyricsSecretKey, query, cts.Token);

        return result.Status switch
        {
            SpicyLyricsStatus.Hit when result.RawJson is { } raw => Content(raw, MediaTypeNames.Application.Json),
            SpicyLyricsStatus.NotConfigured => Conflict(Error("not_configured", "This server has no SpicyLyrics key.")),
            SpicyLyricsStatus.Miss => NotFound(Error(result.ErrorCode ?? "invalid_request", "SpicyLyrics could not search for that.")),
            _ => StatusCode(StatusCodes.Status503ServiceUnavailable, Error(result.ErrorCode ?? "unavailable", "SpicyLyrics is not answering right now. Try again in a minute.")),
        };
    }

    // SpicyLyrics' own error shape, so a client reads one kind of refusal.
    private static object Error(string code, string message) => new { Body = new { error = code, message } };
}
