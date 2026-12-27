using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Jellyfin.Plugin.CascadeServer.LyricStore;
using MediaBrowser.Common.Configuration;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.CascadeServer.LyricFetch;

/// <summary>
/// AMLL's lyric database (github.com/amll-dev/amll-ttml-db): word-timed TTML made by its
/// community, in a public repository. Only its index is downloaded (under 2 MB, kept gzipped at
/// about 500 KB) and searched here, and then the one file of a song someone plays. All of its
/// lyrics would be 3,500 requests for 130 MB, or an archive of the whole repository, over 1 GB,
/// for songs mostly not in the library.
///
/// What its submitters wrote is CC0 and what came from elsewhere keeps its source's terms; the
/// files do not say which is which, so an administrator has to turn it on.
/// </summary>
public class AmllClient
{
    private const string Root = "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/";

    /// <summary>How often a new index is asked for. An unchanged one answers with no body.</summary>
    private static readonly TimeSpan IndexAge = TimeSpan.FromDays(1);

    /// <summary>How long to leave it after GitHub could not be reached.</summary>
    private static readonly TimeSpan RetryAfter = TimeSpan.FromHours(1);

    private static readonly SemaphoreSlim Gate = new(1, 1);
    private static IReadOnlyList<AmllEntry>? _index;
    private static DateTime _next = DateTime.MinValue;

    private readonly ILogger _logger;
    private readonly IApplicationPaths _appPaths;

    /// <summary>Initialises a new instance of <see cref="AmllClient"/>.</summary>
    public AmllClient(ILogger logger, IApplicationPaths appPaths)
    {
        _logger = logger;
        _appPaths = appPaths;
    }

    /// <summary>
    /// The song's sheet. <c>Asked</c> is false when there was no index to look in or the file
    /// could not be fetched, so a miss is only remembered when it was one.
    /// </summary>
    public async Task<(AmllLyrics? Found, bool Asked)> FetchAsync(
        HttpClient client, string title, string artist, string album, int duration, string? isrc, CancellationToken ct)
    {
        try
        {
            if (await IndexAsync(client, ct) is not { } index) return (null, false);
            if (AmllPick.Pick(index, title, artist, album, isrc) is not { } hit) return (null, true);
            using var response = await client.GetAsync(Root + "raw-lyrics/" + hit.Entry.File, ct);
            if (response.StatusCode == HttpStatusCode.NotFound) return (null, true);
            response.EnsureSuccessStatusCode();
            var ttml = await response.Content.ReadAsStringAsync(ct);
            return (AmllPick.FitsLength(ttml, duration, hit.ByIsrc) ? new(hit.Entry.File, hit.Entry.By, ttml) : null, true);
        }
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            _logger.LogDebug(ex, "AMLL fetch failed for \"{Title}\"", title);
            return (null, false);
        }
    }

    /// <summary>One file by its name in the index, for a match picked by hand. Null when it is not in there.</summary>
    public async Task<AmllLyrics?> FileAsync(HttpClient client, string file, CancellationToken ct)
    {
        if (await IndexAsync(client, ct) is not { } index || index.FirstOrDefault(e => e.File == file) is not { } entry) return null;
        using var response = await client.GetAsync(Root + "raw-lyrics/" + entry.File, ct);
        return response.IsSuccessStatusCode ? new(entry.File, entry.By, await response.Content.ReadAsStringAsync(ct)) : null;
    }

    /// <summary>The files that could be a song, or that match words typed. Only the index is read.</summary>
    public async Task<IReadOnlyList<AmllFound>> SearchAsync(HttpClient client, string title, string artist, string? typed, CancellationToken ct)
        => await IndexAsync(client, ct) is { } index ? AmllPick.Search(index, title, artist, typed, 5) : [];

    private async Task<IReadOnlyList<AmllEntry>?> IndexAsync(HttpClient client, CancellationToken ct)
    {
        await Gate.WaitAsync(ct);
        try
        {
            var dir = Path.Combine(DataDir.Root(_appPaths), "amll");
            string file = Path.Combine(dir, "index.jsonl.gz"), tag = Path.Combine(dir, "index.etag");
            if (_index is null && File.Exists(file))
            {
                try
                {
                    await using var packed = new GZipStream(File.OpenRead(file), CompressionMode.Decompress);
                    using var reader = new StreamReader(packed, Encoding.UTF8);
                    _index = AmllPick.Read(await reader.ReadToEndAsync(ct));
                    _next = File.GetLastWriteTimeUtc(file) + IndexAge;
                }
                catch (InvalidDataException)
                {
                    File.Delete(file); // half written: downloaded again below
                }
            }

            if (DateTime.UtcNow < _next) return _index;
            try
            {
                using var request = new HttpRequestMessage(HttpMethod.Get, Root + "metadata/raw-lyrics-index.jsonl");
                if (_index is not null && File.Exists(tag) && EntityTagHeaderValue.TryParse(await File.ReadAllTextAsync(tag, ct), out var etag))
                    request.Headers.IfNoneMatch.Add(etag);
                using var response = await client.SendAsync(request, ct);
                if (response.StatusCode == HttpStatusCode.NotModified)
                {
                    File.SetLastWriteTimeUtc(file, DateTime.UtcNow);
                }
                else
                {
                    response.EnsureSuccessStatusCode();
                    var text = await response.Content.ReadAsStringAsync(ct);
                    var read = AmllPick.Read(text);
                    if (read.Count == 0) throw new InvalidDataException("AMLL's index has no songs in it.");
                    Directory.CreateDirectory(dir);
                    File.Delete(tag); // so a failure below never leaves a new tag on an old index
                    await using (var packed = new GZipStream(File.Create(file), CompressionLevel.SmallestSize))
                        await packed.WriteAsync(Encoding.UTF8.GetBytes(text), ct);
                    if (response.Headers.ETag is { } fresh) await File.WriteAllTextAsync(tag, fresh.ToString(), ct);
                    _index = read;
                    _logger.LogInformation("AMLL lyric index: {Count} files", read.Count);
                }

                _next = DateTime.UtcNow + IndexAge;
            }
            catch (Exception ex) when (!ct.IsCancellationRequested)
            {
                _logger.LogInformation(ex, "AMLL's lyric index could not be downloaded");
                _next = DateTime.UtcNow + RetryAfter;
            }

            return _index;
        }
        finally
        {
            Gate.Release();
        }
    }
}
