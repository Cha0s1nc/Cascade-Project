using System;
using System.Text.Json;
using Jellyfin.Plugin.CascadeServer.Tempo;
using Xunit;

namespace Jellyfin.Plugin.CascadeServer.Tests;

public class TempoTests
{
    /// <summary>A minute of clicks at <paramref name="bpm"/>, with a quieter off-beat and some hiss, as a song would have.</summary>
    private static float[] Clicks(double bpm, int seconds = 60)
    {
        var rate = TempoEstimator.SampleRate;
        var s = new float[rate * seconds];
        var rng = new Random(7);
        for (var i = 0; i < s.Length; i++) s[i] = (float)((rng.NextDouble() - 0.5) * 0.02);
        var beat = 60.0 / bpm;
        for (var n = 0; n * beat < seconds; n++)
        {
            var at = (int)(n * beat * rate);
            var loud = n % 4 == 0 ? 1.0 : 0.7;
            for (var k = 0; k < 400 && at + k < s.Length; k++) s[at + k] += (float)(loud * Math.Exp(-k / 80.0) * Math.Sin(k * 0.9));
        }

        return s;
    }

    [Theory]
    [InlineData(90)]
    [InlineData(120)]
    [InlineData(174)]
    public void EstimatesClickTracks(double bpm)
    {
        var got = TempoEstimator.Estimate(Clicks(bpm));
        Assert.NotNull(got);
        // Speed only: half or double is a right answer for a record (see TempoEstimator).
        var folded = got!.Value;
        while (folded < bpm * 0.75) folded *= 2;
        while (folded > bpm * 1.5) folded /= 2;
        Assert.InRange(folded, bpm * 0.97, bpm * 1.03);
    }

    [Fact]
    public void NoBeatInHiss()
    {
        var rng = new Random(3);
        var s = new float[TempoEstimator.SampleRate * 30];
        for (var i = 0; i < s.Length; i++) s[i] = (float)((rng.NextDouble() - 0.5) * 0.5);
        Assert.Null(TempoEstimator.Estimate(s));
    }

    [Fact]
    public void TooShortIsNull() => Assert.Null(TempoEstimator.Estimate(new float[1000]));

    [Theory]
    [InlineData(0, null)]
    [InlineData(-1, null)]
    [InlineData(39.9, null)]
    [InlineData(300, null)]
    [InlineData(128, 128.0)]
    [InlineData(127.96, 128.0)]
    public void Plausible(double bpm, double? expected) => Assert.Equal(expected, TempoRules.Plausible(bpm));

    [Theory]
    [InlineData("{\"bpm\":0}", null)]
    [InlineData("{\"bpm\":124.5}", 124.5)]
    [InlineData("{\"title\":\"x\"}", null)]
    public void DeezerZeroIsNone(string json, double? expected)
    {
        using var doc = JsonDocument.Parse(json);
        Assert.Equal(expected, TempoRules.Bpm(doc.RootElement));
    }

    [Fact]
    public void StoredAnswerStandsUntilTheFileChanges()
    {
        var mtime = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
        var hit = new TempoRules.Entry(120, "tag", DateTime.UtcNow.AddYears(-1), mtime);
        Assert.True(TempoRules.Current(hit, mtime));
        Assert.False(TempoRules.Current(hit, mtime.AddSeconds(1)));
        Assert.False(TempoRules.Current(null, mtime));

        // A miss is retried after the same 30 days as the explicit lookup.
        Assert.True(TempoRules.Current(new TempoRules.Entry(null, null, DateTime.UtcNow.AddDays(-1), mtime), mtime));
        Assert.False(TempoRules.Current(new TempoRules.Entry(null, null, DateTime.UtcNow.AddDays(-31), mtime), mtime));
    }
}
