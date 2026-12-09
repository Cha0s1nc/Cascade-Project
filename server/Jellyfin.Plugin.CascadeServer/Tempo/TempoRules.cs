using System;
using System.Text.Json;

namespace Jellyfin.Plugin.CascadeServer.Tempo;

/// <summary>The tempo store's rules, apart from Jellyfin so the tests can reach them.</summary>
public static class TempoRules
{
    /// <summary>One song's tempo. A null <c>Bpm</c> is a pass that found nothing.</summary>
    public record Entry(double? Bpm, string? Source, DateTime CheckedUtc, DateTime? FileModifiedUtc);

    /// <summary>How long a pass that found nothing is trusted, the same as the explicit lookup's.</summary>
    public static readonly TimeSpan MissRetry = TimeSpan.FromDays(30);

    /// <summary>A tempo worth keeping: Deezer's 0, and anything outside what music plays at, are none.</summary>
    public static double? Plausible(double? bpm) => bpm is >= 40 and <= 250 ? Math.Round(bpm.Value, 1) : null;

    /// <summary>Whether the stored answer still stands for a file last changed at <paramref name="mtime"/>.</summary>
    public static bool Current(Entry? entry, DateTime? mtime)
        => entry is not null && entry.FileModifiedUtc == mtime && (entry.Bpm is not null || DateTime.UtcNow - entry.CheckedUtc < MissRetry);

    /// <summary>A Deezer track record's tempo; its 0 means it has none.</summary>
    public static double? Bpm(JsonElement track)
        => track.TryGetProperty("bpm", out var b) && b.ValueKind == JsonValueKind.Number && b.GetDouble() > 0 ? b.GetDouble() : null;
}
