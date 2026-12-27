using System.Text.Json;
using Jellyfin.Plugin.CascadeServer.LyricFetch;
using Jellyfin.Plugin.CascadeServer.LyricFormat;
using Xunit;

namespace Jellyfin.Plugin.CascadeServer.Tests;

/// <summary>
/// The Kugou search rules and LRCLIB's word timing, against shared/fixtures/lyric-sources.json,
/// which the desktop and Flutter apps' tests read too.
/// </summary>
public class LyricSourcesTests
{
    private static readonly JsonElement Fixture = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "lyric-sources.json"))).RootElement;

    private static string Str(JsonElement e, string name) => e.GetProperty(name).GetString()!;

    [Fact]
    public void SearchTitles()
    {
        foreach (var pair in Fixture.GetProperty("searchTitle").EnumerateArray())
            Assert.Equal(pair[1].GetString(), KugouMatch.SearchTitle(pair[0].GetString()!));
    }

    [Fact]
    public void KugouSearchesAndMatches()
    {
        foreach (var c in Fixture.GetProperty("kugouSearches").EnumerateArray())
            Assert.Equal(c.GetProperty("searches").EnumerateArray().Select(s => s.GetString()), KugouMatch.Searches(Str(c, "title"), Str(c, "artist")));
        foreach (var c in Fixture.GetProperty("kugouMatches").EnumerateArray())
        {
            var got = KugouMatch.Matches(c.GetProperty("candidates"), Str(c, "title"), Str(c, "artist"), c.GetProperty("durationMs").GetInt32());
            Assert.Equal(c.GetProperty("ids").EnumerateArray().Select(s => s.GetString()), got.Select(m => (string?)m.Id));
        }
    }

    [Fact]
    public void WhichLrcRedHitIsTheSong()
    {
        foreach (var c in Fixture.GetProperty("lrcRedPick").EnumerateArray())
            Assert.Equal(c.GetProperty("isrc").GetString(), LrcRedPick.Pick(c, Str(c, "title"), Str(c, "artist"), c.GetProperty("seconds").GetInt32()));
    }

    [Fact]
    public void WhichAmllFileIsTheSong()
    {
        var amll = Fixture.GetProperty("amll");
        var index = AmllPick.Read(Str(amll, "index"));
        Assert.Equal(4, index.Count);
        foreach (var c in amll.GetProperty("picks").EnumerateArray())
        {
            var got = AmllPick.Pick(index, Str(c, "title"), Str(c, "artist"), Str(c, "album"), c.GetProperty("isrc").GetString());
            Assert.True(c.GetProperty("file").GetString() == got?.Entry.File, Str(c, "why"));
            if (got is not { } hit) continue;
            Assert.Equal(c.GetProperty("by").GetString(), hit.Entry.By);
            Assert.Equal(c.GetProperty("byIsrc").GetBoolean(), hit.ByIsrc);
        }

        List<string> Files(string title, string artist, string? typed) => AmllPick.Search(index, title, artist, typed, 5).Select(f => f.File).ToList();
        Assert.Equal(["3000-3,4-cc-cc.ttml", "2000-2-bbbb.ttml", "1000-1-aaaa.ttml"], Files("Paper Moon", "The Example", null));
        Assert.Equal(["4000-4-dddd.ttml"], Files("x", "y", "someone else paper moon"));
        Assert.Equal(["2000-2-bbbb.ttml"], Files("x", "y", "紙の月"));
        Assert.Empty(Files("x", "y", "moon"));
        Assert.False(AmllPick.IsFile("../../evil.ttml"));

        foreach (var c in amll.GetProperty("lengths").EnumerateArray())
            Assert.True(c.GetProperty("fits").GetBoolean() == AmllPick.FitsLength(Str(c, "ttml"), c.GetProperty("seconds").GetInt32(), c.GetProperty("byIsrc").GetBoolean()), Str(c, "why"));
    }

    [Fact]
    public void WhichKaraokeIsTheSong()
    {
        foreach (var c in Fixture.GetProperty("mugenPick").EnumerateArray())
            Assert.True(c.GetProperty("kid").GetString() == MugenPick.Pick(c.GetProperty("answer"), Str(c, "title"), Str(c, "artist"), c.GetProperty("seconds").GetInt32())?.Kid, Str(c, "why"));
        Assert.Equal("Uh oh Paper Moon The Example", MugenPick.Query("\"Uh-oh\" - Paper Moon", "-The Example"));
    }

    [Fact]
    public void KaraokeFilesKeepTheirTimedLines()
    {
        foreach (var c in Fixture.GetProperty("mugenFile").EnumerateArray())
        {
            var source = MugenPick.Source(Str(c, "ass"));
            Assert.DoesNotContain(",fx,", source);
            if (!c.TryGetProperty("romanized", out var romanized)) continue;
            Assert.NotEmpty(source);
            Assert.True(romanized.GetBoolean() == MugenPick.Romanized(source, c.GetProperty("langs").EnumerateArray().Select(l => l.GetString()!).ToList()), Str(c, "why"));
        }
    }

    [Fact]
    public void WhichLrcmuxAnswerIsTheSong()
    {
        foreach (var c in Fixture.GetProperty("lrcmux").EnumerateArray())
            Assert.True(c.GetProperty("fits").GetBoolean() == LrcmuxPick.Fits(c.GetProperty("answer"), Str(c, "title"), Str(c, "artist"), c.GetProperty("seconds").GetInt32()), Str(c, "why"));
    }

    [Theory]
    [InlineData("Various Artists", "The Example", "The Example")]
    [InlineData("The Example", "The Example, Someone", "The Example")]
    [InlineData(null, "The Example", "The Example")]
    [InlineData("Various Artists", null, "Various Artists")]
    [InlineData(null, null, "")]
    public void ACompilationIsLookedUpByTheSongsOwnArtist(string? albumArtist, string? artist, string want)
        => Assert.Equal(want, KugouMatch.LookupArtist(albumArtist, artist));

    [Fact]
    public void Lyricsfiles()
    {
        foreach (var c in Fixture.GetProperty("lyricsfile").EnumerateArray())
        {
            var lines = Lyricsfile.Parse(Str(c, "input"), Str(c, "synced"));
            var want = c.GetProperty("lines");
            if (want.ValueKind == JsonValueKind.Null)
            {
                Assert.Null(lines);
                continue;
            }

            Assert.NotNull(lines);
            Assert.Equal(want.GetArrayLength(), lines.Count);
            foreach (var (line, w) in lines.Zip(want.EnumerateArray()))
            {
                Assert.Equal(w.GetProperty("words").ValueKind == JsonValueKind.Null, line.LineTimed);
                Assert.Equal(w.GetProperty("start").GetInt64(), (long)Math.Round(line.Start * 10_000_000));
                if (line.LineTimed) continue;
                var words = w.GetProperty("words").EnumerateArray().ToList();
                Assert.Equal(words.Select(x => (x[0].GetInt64(), x[1].GetInt64(), x[2].GetString()!.Trim())),
                    line.Lead.Select(s => ((long)Math.Round(s.Start * 10_000_000), (long)Math.Round(s.End * 10_000_000), s.Text)));
            }
        }
    }

    [Fact]
    public void ALyricsfileIsStoredAsEnhancedLrc()
    {
        var c = Fixture.GetProperty("lyricsfile")[0];
        Assert.Equal(
            "[00:01.02]<00:01.02>It's <00:01.30>a <00:01.50>paper <00:02.10>moon <00:03.50>\n"
            + "[00:05.00](ah, ah, ah)\n"
            + "[00:08.00]<00:08.00>Two <00:08.60>words <00:09.00>",
            TtmlLyrics.ToEnhancedLrc(Lyricsfile.Parse(Str(c, "input"), Str(c, "synced"))!));
    }
}
