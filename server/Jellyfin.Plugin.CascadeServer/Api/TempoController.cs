using System;
using System.Net.Mime;
using System.Threading;
using System.Threading.Tasks;
using Jellyfin.Plugin.CascadeServer.Tempo;
using MediaBrowser.Common.Configuration;
using MediaBrowser.Controller.Entities.Audio;
using MediaBrowser.Controller.Library;
using MediaBrowser.Controller.MediaEncoding;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.CascadeServer.Api;

/// <summary>
/// A song's tempo, for Cascade's vinyl cover to turn at (see <see cref="TempoResolver"/>). Found on
/// the first request when the scheduled task has not reached the song yet.
/// </summary>
[ApiController]
[Route("CascadeServer/Tempo")]
[Authorize]
[Produces(MediaTypeNames.Application.Json)]
public class TempoController : ControllerBase
{
    // One song at a time: a burst of requests should not start a burst of ffmpegs.
    private static readonly SemaphoreSlim OneAtATime = new(1, 1);

    private readonly ILibraryManager _libraryManager;
    private readonly TempoResolver _resolver;

    /// <summary>Initialises a new instance of <see cref="TempoController"/>.</summary>
    public TempoController(
        ILibraryManager libraryManager, IApplicationPaths appPaths, IHttpClientFactory httpClientFactory,
        IMediaEncoder mediaEncoder, ILogger<TempoController> logger)
    {
        _libraryManager = libraryManager;
        _resolver = new TempoResolver(logger, appPaths, httpClientFactory, mediaEncoder.EncoderPath);
    }

    /// <summary>The song's tempo.</summary>
    /// <response code="200"><c>{ "bpm": 120.0 | null, "source": "tag" | "deezer" | "estimate" | null }</c>.</response>
    /// <response code="404">No such song.</response>
    [HttpGet("{itemId}")]
    [ProducesResponseType(StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public async Task<IActionResult> Get([FromRoute] Guid itemId, CancellationToken ct)
    {
        if (_libraryManager.GetItemById(itemId) is not Audio item) return NotFound();
        await OneAtATime.WaitAsync(ct);
        try
        {
            var e = await _resolver.ResolveAsync(item, ct);
            return Ok(new { bpm = e.Bpm, source = e.Source });
        }
        finally
        {
            OneAtATime.Release();
        }
    }
}
