# Auto-timing trial

Can Cascade Server work out word by word timing from the song itself, well enough to swell on held notes and go quiet on pauses? This times about 20 of your songs and gives you a page to judge them on. It is not part of the plugin, and nothing is released with it.

## What it needs

- Python 3.10 or newer, `ffmpeg` and `ffprobe`
- About 3 GB of free memory, 3 GB of disk, and roughly two minutes a song on four CPU cores (measured with the same models and no song, so call it a guess)
- Songs with a line-synced `.lrc` beside them, in English or another language in the Latin alphabet. The aligner learned English, so the others are a stretch

It runs anywhere that can read the music: the server, or a Mac with the music folder mounted.

```bash
python3 -m venv venv && . venv/bin/activate
pip install torch torchaudio demucs --extra-index-url https://download.pytorch.org/whl/cpu
```

The first run downloads the two models from Meta: Demucs v4 (`htdemucs`) and wav2vec2 (`WAV2VEC2_ASR_BASE_960H`), about 450 MB. Nothing about your music is sent anywhere.

## Running it

```bash
python3 trial.py pick /path/to/music
```

Writes 20 songs to `songs.txt`: one per artist, spread over genres, only ones that have an `.lrc` and no `.slrc`. **Swap in songs you know by heart**, and make sure there are a few of each:

- a slow song with long held notes, which is the whole point
- something fast or rapped
- something loud and dense, where the voice is buried
- a live version or a choir, where it will probably struggle

```bash
python3 trial.py time
```

Everything goes in `out/`. The music folder is only read. Stop it whenever, it picks up where it was. `--threads 2` leaves the server room to breathe.

## Judging it

Open `out/judge.html` (copy the whole `out` folder over if the server has no screen). For each song:

1. **Words light up on time.** Watch a verse and a chorus. Good means you would not notice it is automatic.
2. **Held notes held, pauses quiet.** Watch the lamp. It should stay on through a held note and go off the moment nobody sings. This is the one Kugou fails.

**Copy the results** gives you a spreadsheet's worth to paste.

Worth building into the server: 16 of 20 good on both. If word starts are good and holds are not, it can still do word by word without swells. Under 12 good starts, drop it.

## Trying it in Cascade

```bash
python3 trial.py write        # all of them, or: write 3 7 12
python3 trial.py undo
```

`write` puts an `.slrc` beside each song, in the same format the lyrics editor saves. It never replaces a file: a song that has an `.slrc` is left alone, and no other file is touched. `undo` removes only what `write` made, and keeps one you edited since.
