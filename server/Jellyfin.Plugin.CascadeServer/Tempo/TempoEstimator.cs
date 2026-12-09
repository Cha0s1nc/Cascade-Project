using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace Jellyfin.Plugin.CascadeServer.Tempo;

/// <summary>
/// A song's tempo guessed from its sound, for when neither the file nor Deezer has one. Speed only,
/// and allowed to land on half or double the real tempo: Cascade folds it into a record's speed
/// range, where both read the same. Energy-flux onsets, then the strongest repeat between 60 and
/// 200 BPM, weighted toward 120.
/// </summary>
public static class TempoEstimator
{
    /// <summary>The sample rate the audio is decoded at: plenty for onsets, and a quarter of the work.</summary>
    public const int SampleRate = 11025;

    private const int Hop = 256;
    private const int Window = 512;

    /// <summary>The tempo of mono <paramref name="samples"/> at <paramref name="rate"/> Hz, or null with no steady beat.</summary>
    public static double? Estimate(ReadOnlySpan<float> samples, int rate = SampleRate)
    {
        var frames = (samples.Length - Window) / Hop;
        if (frames < 200) return null;

        // How much louder each frame is than the last, on a log scale, rises only.
        var onset = new double[frames];
        var prev = 0.0;
        for (var f = 0; f < frames; f++)
        {
            var e = 0.0;
            var s = samples.Slice(f * Hop, Window);
            foreach (var v in s) e += v * v;
            var level = Math.Log(1 + (1000 * e / Window));
            onset[f] = f == 0 ? 0 : Math.Max(0, level - prev);
            prev = level;
        }

        var mean = 0.0;
        foreach (var o in onset) mean += o;
        mean /= frames;
        for (var f = 0; f < frames; f++) onset[f] -= mean;

        double Ac(int lag)
        {
            var sum = 0.0;
            for (var i = 0; i + lag < frames; i++) sum += onset[i] * onset[i + lag];
            return sum / (frames - lag);
        }

        var zero = Ac(0);
        if (zero <= 0) return null;
        var fps = (double)rate / Hop;
        var minLag = (int)Math.Floor(60 * fps / 200);
        var maxLag = (int)Math.Ceiling(60 * fps / 60);
        var ac = new double[maxLag + 2];
        for (var lag = minLag - 1; lag <= maxLag + 1; lag++) ac[lag] = Ac(lag);

        // Most music sits near 120; a wide prior (an octave either way) breaks near-ties.
        var best = -1;
        var bestScore = double.MinValue;
        for (var lag = minLag; lag <= maxLag; lag++)
        {
            var bpm = 60 * fps / lag;
            var octaves = Math.Log2(bpm / 120);
            var score = ac[lag] * Math.Exp(-0.5 * octaves * octaves);
            if (score > bestScore)
            {
                bestScore = score;
                best = lag;
            }
        }

        if (best < 0 || ac[best] / zero < 0.1) return null;

        // Between frames: the peak of a parabola through the best lag and its neighbors.
        double a = ac[best - 1], b = ac[best], c = ac[best + 1];
        var denom = a - (2 * b) + c;
        var shift = denom == 0 ? 0 : Math.Clamp(0.5 * (a - c) / denom, -0.5, 0.5);
        return Math.Round(60 * fps / (best + shift), 1);
    }

    /// <summary>
    /// A minute of the song from 30% in (or the start of a short one), as mono floats, through
    /// Jellyfin's ffmpeg. Null when ffmpeg fails.
    /// </summary>
    public static async Task<float[]?> DecodeAsync(string ffmpeg, string path, double? seconds, CancellationToken ct)
    {
        var start = seconds is > 90 ? seconds.Value * 0.3 : 0;
        var psi = new ProcessStartInfo(ffmpeg) { RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false };
        foreach (var a in new[]
                 {
                     "-hide_banner", "-loglevel", "error", "-ss", start.ToString("0.###", System.Globalization.CultureInfo.InvariantCulture),
                     "-t", "60", "-i", path, "-vn", "-ac", "1", "-ar", SampleRate.ToString(System.Globalization.CultureInfo.InvariantCulture),
                     "-f", "f32le", "pipe:1",
                 })
        {
            psi.ArgumentList.Add(a);
        }

        using var process = Process.Start(psi);
        if (process is null) return null;
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(60));
        var stderr = process.StandardError.ReadToEndAsync(timeout.Token);
        using var pcm = new MemoryStream();
        try
        {
            await process.StandardOutput.BaseStream.CopyToAsync(pcm, timeout.Token);
            await process.WaitForExitAsync(timeout.Token);
        }
        catch (OperationCanceledException)
        {
            process.Kill(entireProcessTree: true);
            throw;
        }

        await stderr;
        if (process.ExitCode != 0 || pcm.Length < 4) return null;
        var floats = new float[pcm.Length / 4];
        Buffer.BlockCopy(pcm.GetBuffer(), 0, floats, 0, floats.Length * 4);
        return floats;
    }
}
