using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Jellyfin.Plugin.CascadeServer.Explicit;
using Jellyfin.Plugin.CascadeServer.LyricFetch;
using Jellyfin.Plugin.CascadeServer.LyricStore;
using MediaBrowser.Common.Configuration;
using MediaBrowser.Controller.Entities.Audio;
using Microsoft.Extensions.Logging;
using static Jellyfin.Plugin.CascadeServer.Tempo.TempoRules;

namespace Jellyfin.Plugin.CascadeServer.Tempo;

/// <summary>
/// Works out a song's tempo (BPM), first hit wins: the file's own BPM tag, then Deezer (whose
/// <c>bpm</c> is often 0, which counts as none), then <see cref="TempoEstimator"/> on the audio.
/// Cascade turns its vinyl cover at it. Kept in tempo.json, redone when the file changes; a song
/// with no answer is tried again after 30 days.
/// </summary>
public sealed class TempoResolver
{
    /// <summary>The store, shared by the route and the scheduled task.</summary>
    public static readonly JsonStore<Entry> Store = new("tempo.json");

    private readonly ILogger _logger;
    private readonly IApplicationPaths _appPaths;
    private readonly IHttpClientFactory _httpClientFactory;
    private readonly string? _ffmpeg;

    /// <summary>Initialises a new instance of <see cref="TempoResolver"/>.</summary>
    /// <param name="logger">Where lookup trouble is logged.</param>
    /// <param name="appPaths">Where tempo.json lives.</param>
    /// <param name="httpClientFactory">For Deezer.</param>
    /// <param name="ffmpeg">Jellyfin's ffmpeg, for the estimate; null leaves it out.</param>
    public TempoResolver(ILogger logger, IApplicationPaths appPaths, IHttpClientFactory httpClientFactory, string? ffmpeg)
    {
        _logger = logger;
        _appPaths = appPaths;
        _httpClientFactory = httpClientFactory;
        _ffmpeg = ffmpeg;
    }

    /// <summary>
    /// The explicit lookup's Deezer track record carries a BPM too: kept here so the tempo pass need
    /// not ask again. Only fills a gap; never replaces the file's own tag or an answer already found.
    /// </summary>
    public static void Offer(IApplicationPaths appPaths, Guid id, double? bpm, DateTime? mtime)
    {
        if (Plausible(bpm) is not { } b || !Plugin.Config.TempoLookupDeezer) return;
        var entry = Store.Get(appPaths, id);
        if (entry?.Bpm is not null && entry.FileModifiedUtc == mtime) return;
        Store.Set(appPaths, id, new Entry(b, "deezer", DateTime.UtcNow, mtime));
    }

    /// <summary>The song's tempo, found now if it is not known yet.</summary>
    public async Task<Entry> ResolveAsync(Audio item, CancellationToken ct)
    {
        var path = item.Path;
        DateTime? mtime = path is not null && System.IO.File.Exists(path) ? System.IO.File.GetLastWriteTimeUtc(path) : null;
        var entry = Store.Get(_appPaths, item.Id);
        if (Current(entry, mtime)) return entry!;

        Entry Save(double? bpm, string? source)
        {
            var e = new Entry(bpm, bpm is null ? null : source, DateTime.UtcNow, mtime);
            Store.Set(_appPaths, item.Id, e);
            return e;
        }

        var tag = mtime is not null ? TagReader.Read(path!) : null;
        if (Plausible(tag?.Bpm) is { } tagged) return Save(tagged, "tag");

        var cfg = Plugin.Config;
        double? seconds = item.RunTimeTicks is { } ticks ? TimeSpan.FromTicks(ticks).TotalSeconds : null;
        if (cfg.TempoLookupDeezer)
        {
            try
            {
                using var client = LyricsFetcher.CreateHttpClient(_httpClientFactory);
                if (Plausible(await AskDeezerAsync(client, item, seconds, tag?.Isrc, ct)) is { } found) return Save(found, "deezer");
            }
            catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or JsonException && !ct.IsCancellationRequested)
            {
                // Trouble at Deezer says nothing about the song: fall through to the estimate.
                _logger.LogInformation("Tempo lookup for {Title} failed: {Message}", item.Name, ex.Message);
            }
        }

        if (cfg.TempoEstimate && _ffmpeg is not null && mtime is not null)
        {
            var samples = await TempoEstimator.DecodeAsync(_ffmpeg, path!, seconds, ct);
            if (samples is not null && Plausible(TempoEstimator.Estimate(samples)) is { } guessed) return Save(guessed, "estimate");
        }

        return Save(null, null);
    }

    private static async Task<double?> AskDeezerAsync(HttpClient client, Audio item, double? seconds, string? isrc, CancellationToken ct)
    {
        var artists = item.Artists.Concat(item.AlbumArtists).Where(a => !string.IsNullOrWhiteSpace(a)).Distinct().ToArray();
        bool Matches(JsonElement t) => TitleMatch.IsMatch(
            artists,
            item.Name,
            seconds,
            t.TryGetProperty("artist", out var a) && a.TryGetProperty("name", out var n) ? n.GetString() : null,
            t.TryGetProperty("title", out var ti) ? ti.GetString() : null,
            t.TryGetProperty("duration", out var d) && d.ValueKind == JsonValueKind.Number ? d.GetDouble() : null);

        if (isrc is not null)
        {
            using var doc = await ExplicitResolver.GetJsonAsync(client, ExplicitResolver.DeezerGate, $"https://api.deezer.com/track/isrc:{Uri.EscapeDataString(isrc)}", ct);
            if (doc is not null && doc.RootElement.ValueKind == JsonValueKind.Object && !doc.RootElement.TryGetProperty("error", out _) && Matches(doc.RootElement))
            {
                if (Bpm(doc.RootElement) is { } b) return b;
            }
        }

        // Search results carry no BPM: the closest match's own record does.
        var q = Uri.EscapeDataString($"{artists.FirstOrDefault()} {item.Name}");
        long? id = null;
        using (var doc = await ExplicitResolver.GetJsonAsync(client, ExplicitResolver.DeezerGate, $"https://api.deezer.com/search?q={q}&limit=25", ct))
        {
            if (doc is not null && doc.RootElement.TryGetProperty("data", out var data) && data.ValueKind == JsonValueKind.Array)
            {
                id = data.EnumerateArray()
                    .Where(Matches)
                    .OrderBy(t => seconds is null || !t.TryGetProperty("duration", out var d) ? 0 : Math.Abs(d.GetDouble() - seconds.Value))
                    .Select(t => t.TryGetProperty("id", out var i) && i.ValueKind == JsonValueKind.Number ? i.GetInt64() : (long?)null)
                    .FirstOrDefault(i => i is not null);
            }
        }

        if (id is null) return null;
        using var track = await ExplicitResolver.GetJsonAsync(client, ExplicitResolver.DeezerGate, $"https://api.deezer.com/track/{id}", ct);
        return track is null ? null : Bpm(track.RootElement);
    }
}
