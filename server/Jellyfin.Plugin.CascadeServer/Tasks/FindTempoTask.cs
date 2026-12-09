using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using Jellyfin.Data.Enums;
using Jellyfin.Plugin.CascadeServer.Tempo;
using MediaBrowser.Common.Configuration;
using MediaBrowser.Controller.Entities;
using MediaBrowser.Controller.Entities.Audio;
using MediaBrowser.Controller.Library;
using MediaBrowser.Controller.MediaEncoding;
using MediaBrowser.Model.Tasks;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.CascadeServer.Tasks;

/// <summary>
/// A library-wide pass that finds each song's tempo (see <see cref="TempoResolver"/>). Songs already
/// answered are skipped, so a repeat run only does what changed.
/// </summary>
public class FindTempoTask : IScheduledTask
{
    private readonly ILibraryManager _libraryManager;
    private readonly IApplicationPaths _appPaths;
    private readonly ILogger<FindTempoTask> _logger;
    private readonly IHttpClientFactory _httpClientFactory;
    private readonly IMediaEncoder _mediaEncoder;

    /// <summary>Initialises a new instance of <see cref="FindTempoTask"/>.</summary>
    public FindTempoTask(
        ILibraryManager libraryManager, IApplicationPaths appPaths, ILogger<FindTempoTask> logger, IHttpClientFactory httpClientFactory,
        IMediaEncoder mediaEncoder)
    {
        _libraryManager = libraryManager;
        _appPaths = appPaths;
        _logger = logger;
        _httpClientFactory = httpClientFactory;
        _mediaEncoder = mediaEncoder;
    }

    /// <inheritdoc/>
    public string Name => "Find song tempos";

    /// <inheritdoc/>
    public string Key => "CascadeServerFindTempo";

    /// <inheritdoc/>
    public string Description =>
        "Finds each song's tempo for Cascade's vinyl cover: the file's own BPM tag, then Deezer, then an estimate from a " +
        "minute of the audio (each switchable in Cascade Server's settings). Songs with no answer are tried again after 30 days.";

    /// <inheritdoc/>
    public string Category => "Cascade Server";

    /// <inheritdoc/>
    public IEnumerable<TaskTriggerInfo> GetDefaultTriggers()
    {
        yield return new TaskTriggerInfo
        {
            Type = TaskTriggerInfoType.WeeklyTrigger,
            DayOfWeek = DayOfWeek.Sunday,
            // After Find explicit songs (5:00), whose Deezer lookups already bring many tempos.
            TimeOfDayTicks = TimeSpan.FromHours(6).Ticks,
        };
    }

    /// <inheritdoc/>
    public async Task ExecuteAsync(IProgress<double> progress, CancellationToken cancellationToken)
    {
        var items = _libraryManager.GetItemList(new InternalItemsQuery
        {
            IncludeItemTypes = [BaseItemKind.Audio],
            Recursive = true,
        }).OfType<Audio>().Where(a => a.Path is not null).ToList();

        var resolver = new TempoResolver(_logger, _appPaths, _httpClientFactory, _mediaEncoder.EncoderPath);
        for (var i = 0; i < items.Count; i++)
        {
            // Cancelling stops between songs; whatever was answered is already stored.
            cancellationToken.ThrowIfCancellationRequested();
            try
            {
                await resolver.ResolveAsync(items[i], cancellationToken);
            }
            catch (Exception ex) when (!cancellationToken.IsCancellationRequested)
            {
                _logger.LogWarning(ex, "Tempo check failed for {Title}", items[i].Name);
            }

            progress.Report(100.0 * (i + 1) / items.Count);
        }
    }
}
