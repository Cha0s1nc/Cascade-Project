"""python3 -m unittest, from this folder. Needs no models; the alignment test needs torch."""
import json, tempfile, unittest
from pathlib import Path
import trial


class Trial(unittest.TestCase):
    def test_lrc(self):
        got = trial.parse_lrc('\ufeff[ar:X]\n[offset:+500]\n[00:10.50][00:20.5]<00:10.50>Paper <00:11.0>lanterns\n[00:15.00]\n')
        self.assertEqual(got, [(10.0, ['Paper', 'lanterns']), (14.5, []), (20.0, ['Paper', 'lanterns'])])

    def test_letters(self):
        self.assertEqual([trial.letters(w) for w in ['Don\u2019t,', 'café', "'cause", '7', '夜']], ["DON'T", 'CAFE', 'CAUSE', '', ''])

    def test_windows_stop_at_an_empty_line(self):
        self.assertEqual(trial.windows([(1.0, ['a']), (4.0, []), (30.0, ['b'])], 100), [(0.30000000000000004, 4.5, ['a']), (29.3, 50.0, ['b'])])

    def test_a_held_note_and_a_pause(self):
        # One word, its last letter found at 0.5 s, the next word at 5 s.
        held = [1.0] * 300 + [0.01] * 300
        pause = [1.0] * 60 + [0.01] * 540
        dip = [1.0] * 100 + [0.01] * 5 + [1.0] * 100 + [0.0] * 400
        self.assertAlmostEqual(trial.voice_end(held, 0, 0.5, 5), 3.0)
        self.assertAlmostEqual(trial.voice_end(pause, 0, 0.5, 5), 0.6)
        self.assertAlmostEqual(trial.voice_end(dip, 0, 0.5, 5), 2.05)
        self.assertAlmostEqual(trial.voice_end(held, 0, 0.5, 2), 2.0)

    def test_alignment(self):
        try:
            import torch, torchaudio  # noqa: F401
        except ImportError:
            self.skipTest('no torch')
        # A line of "AB 7 BA" the fake aligner hears at known steps, after a second of nothing.
        spell = {'-': 0, 'A': 1, 'B': 2}
        heard = torch.full((250, 3), 0.01)
        heard[:, 0] = 1.0
        for step, c in {50: 'A', 60: 'B', 120: 'B', 130: 'A'}.items():
            heard[step:step + 2] = 0.01
            heard[step:step + 2, spell[c]] = 1.0
        times, sure = trial.align_line(heard.log_softmax(-1), ['AB', '7', 'BA'], spell)
        self.assertEqual([[round(x, 2) for x in t] for t in times], [[1.0, 1.24], [1.24, 2.4], [2.4, 2.64]])
        self.assertTrue(0 < sure <= 1)
        self.assertIsNone(trial.align_line(heard[:3].log_softmax(-1), ['AB', 'BA'], spell))

    def test_write_never_replaces_and_undo_only_takes_its_own(self):
        with tempfile.TemporaryDirectory() as d:
            d, out = Path(d), Path(d, 'out')
            out.mkdir()
            songs = []
            for n, name in enumerate(['a', 'b', 'c'], 1):
                (d / f'{name}.flac').write_bytes(b'')
                (out / f'{n:02d}.ttml').write_text(f'<tt>{n}</tt>')
                songs.append({'n': n, 'path': str(d / f'{name}.flac')})
            (out / 'songs.json').write_text(json.dumps(songs))
            (d / 'a.slrc').write_text('[00:01.00]mine')
            (d / 'b.lrc').write_text('[00:01.00]line')
            trial.main(['--out', str(out), 'write'])
            self.assertEqual((d / 'a.slrc').read_text(), '[00:01.00]mine')
            self.assertEqual((d / 'b.slrc').read_text(), '<tt>2</tt>')
            (d / 'c.slrc').write_text('edited')
            trial.main(['--out', str(out), 'undo'])
            self.assertEqual(sorted(p.name for p in d.glob('*.slrc')), ['a.slrc', 'c.slrc'])
            self.assertEqual((d / 'b.lrc').read_text(), '[00:01.00]line')

    def test_ttml(self):
        got = trial.ttml([{'text': 'R&B up', 'start': 61, 'end': 63.25, 'words': [['R&B', 61, 62], ['up', 62.5, 63.25]]},
                          {'text': '7 8', 'start': 70, 'end': 72, 'words': None}])
        self.assertIn('<span begin="01:01.000" end="01:02.000">R&amp;B</span> <span begin="01:02.500" end="01:03.250">up</span>', got)
        self.assertIn('<p begin="01:10.000" end="01:12.000" ttm:agent="v1">7 8</p>', got)


if __name__ == '__main__':
    unittest.main()
