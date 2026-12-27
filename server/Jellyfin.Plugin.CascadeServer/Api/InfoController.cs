using System.Net.Mime;
using System.Threading.Tasks;
using MediaBrowser.Controller.Net;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Jellyfin.Plugin.CascadeServer.Api;

/// <summary>
/// Tells a client whether this plugin is installed, and what it can do.
///
/// Cascade needs to know so it can disable the features that depend on this
/// plugin rather than offering controls that quietly do nothing. It cannot ask
/// Jellyfin: listing plugins requires elevation, and Cascade signs in as a
/// normal user. The lyrics route cannot answer either, because a server
/// without the plugin and a track without lyrics both come back 404.
///
/// Reaching this route at all is the answer, so a client only needs the
/// status. The body is there for a client that wants to know what this build
/// supports rather than assuming from a version number.
///
/// Any authenticated user can call it. It stays behind auth because there is no
/// reason to tell an unauthenticated scanner what is installed.
/// </summary>
[ApiController]
[Route("CascadeServer/Info")]
[Route("CascadeLyrics/Info")] // Old plugin name. Drop a couple of releases after 2.0.0.0.
[Produces(MediaTypeNames.Application.Json)]
public class InfoController : ControllerBase
{
    /// <summary>
    /// What this plugin build supports, for a client that has to work against
    /// several. A client should treat an unknown entry as something it does not
    /// understand rather than an error, and a missing entry as unsupported.
    /// </summary>
    private static readonly string[] Capabilities =
    {
        "lyrics-read",     // GET  /CascadeServer/Lyrics/{itemId}
        "lyrics-write",    // POST and DELETE on the same route
        "karaoke",         // word-level .slrc, not just line-level .lrc
        "server-style",    // GET, PUT and DELETE /CascadeServer/Style
        "explicit",        // POST /CascadeServer/Explicit/Query, GET and PUT /CascadeServer/Explicit/{itemId}
        "animated-art",    // GET /CascadeServer/AnimatedArt/{albumId} and /File, PUT, DELETE, TidalAlbum, Refresh
        "playlist-edit",   // POST and DELETE /CascadeServer/Playlists/{id}/Image, PUT .../Details
        "announcements",   // GET /CascadeServer/Announcements
        "ttml-lyrics",     // GET /CascadeServer/Lyrics/{itemId}?ttml=true can answer type "ttml"; non-admin saves are the user's own
        "unison",          // GET /CascadeServer/Lyrics/{itemId}?unison=true can answer type "unison": Unison's answer as received
        "tempo",           // GET /CascadeServer/Tempo/{itemId}: { bpm, source }, for the vinyl cover's spin
    };

    // Only when the editor's page is built into this plugin: /CascadeServer/Editor/ and
    // /CascadeServer/EditorApi/ (see EditorController).
    private const string LyricsEditor = "lyrics-editor";

    // Only while a SpicyLyrics key is set: GET ?syllable=true can then return a raw
    // SpicyLyrics body (the track is resolved in LyricsFetcher.TrySpicyAsync), and
    // /CascadeServer/SpotifyId/{itemId} links a song to a track by hand.
    private const string Syllable = "syllable";
    private const string SpotifyLink = "spotify-link";

    // Also only with a key: GET /CascadeServer/SpicyLyrics/Search?itemId= finds tracks for a
    // person fixing a wrong match by hand (SpicyLyricsSearchController).
    private const string SpicySearch = "spicy-search";

    // Only while an administrator has AMLL's lyric database on:
    // GET /CascadeServer/Lyrics/{itemId}/Amll, and ?amll=true on the lyrics themselves.
    private const string Amll = "amll";

    // While an administrator has Karaoke Mugen on (the default):
    // GET /CascadeServer/Lyrics/{itemId}?mugen=true can answer type "mugen".
    private const string KaraokeMugen = "karaoke-mugen";

    // Only while an administrator has lrc.red on: GET /CascadeServer/Lyrics/{itemId}?lrcRed=true
    // can answer type "lrcred".
    private const string LrcRed = "lrc-red";

    // Only while an administrator has lrcmux on: GET /CascadeServer/Lyrics/{itemId}?lrcmux=true
    // can answer type "lrcmux".
    private const string Lrcmux = "lrcmux";

    // Only while art links are on (ArtSourceMode "link"): GET /CascadeServer/ArtLink/Artist/{id}
    // and /Album/{id} redirect to a picture for items Jellyfin has no image for.
    private const string ArtLinksCapability = "art-links";

    /// <summary>
    /// Reports that the plugin is present, with its version and capabilities.
    /// </summary>
    /// <response code="200">
    /// Returns <c>{ "name": "...", "version": "...", "capabilities": [...], "spotifyLinkServerWide": bool }</c>,
    /// the last saying whether this user's Spotify links apply to the whole server.
    /// Reaching this at all is the answer: a server without the plugin has no
    /// such route and returns 404.
    /// </response>
    [HttpGet]
    [Authorize]
    [ProducesResponseType(StatusCodes.Status200OK)]
    public async Task<IActionResult> GetInfo([FromServices] IAuthorizationContext auth)
    {
        var spicy = !string.IsNullOrWhiteSpace(Plugin.Config.SpicyLyricsSecretKey);
        return Ok(new
        {
            name = "Cascade Server",
            version = Plugin.Instance?.Version?.ToString() ?? "0.0.0.0",
            capabilities = (string[])[.. Capabilities, .. spicy ? (string[])[Syllable, SpotifyLink, SpicySearch] : [], .. Jellyfin.Plugin.CascadeServer.ArtLinks.ArtLinkService.Enabled ? (string[])[ArtLinksCapability] : [], .. Plugin.Config.AmllLyrics ? (string[])[Amll] : [], .. Plugin.Config.KaraokeMugen ? (string[])[KaraokeMugen] : [], .. Plugin.Config.LrcRedLyrics ? (string[])[LrcRed] : [], .. Plugin.Config.LrcmuxLyrics ? (string[])[Lrcmux] : [], .. EditorController.Built ? (string[])[LyricsEditor] : []],
            // For this user: whether their Spotify links apply to the whole server, or
            // stay on their own computer (see SpotifyLinkPermission).
            spotifyLinkServerWide = spicy && await SpotifyLinkPermission.ServerWideAsync(auth, HttpContext),
            // For this user: whether they may set explicit ratings by hand.
            canEditExplicit = await SpotifyLinkPermission.AllowedAsync(auth, HttpContext, Plugin.Config.ExplicitEditUsers),
            // For this user: whether they may upload, remove and link animated album art.
            canEditAnimatedArt = await SpotifyLinkPermission.AllowedAsync(auth, HttpContext, Plugin.Config.AnimatedArtEditUsers),
        });
    }
}
