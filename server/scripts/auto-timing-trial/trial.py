#!/usr/bin/env python3
"""Auto-timing trial: times the words of about 20 songs from their audio, to see whether it is
good enough for the server plugin to do by itself. See README.md.

  python3 trial.py pick /path/to/music    choose the songs (songs.txt, yours to edit)
  python3 trial.py time                   time them into out/, touching nothing in the library
  open out/judge.html                     listen, watch, score
  python3 trial.py write [numbers]        put the timing beside the songs, only where none exists
  python3 trial.py undo                   take back exactly what write added

Needs line-synced lyrics (.lrc) beside a song: they say what is sung and roughly when, and each
line is timed on its own from there. The singing is split from the music (Demucs), the words are
lined up with it (wav2vec2 forced alignment), and a word ends where the voice does.
"""
import argparse, hashlib, json, os, random, re, shutil, subprocess, sys, time, unicodedata
from pathlib import Path
from xml.sax.saxutils import escape

HERE = Path(__file__).resolve().parent
AUDIO = {'.flac', '.mp3', '.m4a', '.ogg', '.opus', '.wav', '.aiff', '.aif', '.wma'}
RATE = 16000        # what the aligner hears
FRAME = 0.02        # one aligner step, in seconds
HOP = 0.01          # one loudness step, in seconds


# ── Lyrics ───────────────────────────────────────────────────────────────────

def parse_lrc(text):
    """[(seconds, words)] in order. An empty line stays: it says the one before it is over."""
    offset, lines = 0.0, []
    for raw in text.lstrip('\ufeff').splitlines():
        if m := re.match(r'\s*\[offset:\s*([+-]?\d+)\s*\]', raw, re.I):
            offset = int(m[1]) / 1000
            continue
        stamps = re.match(r'\s*((?:\[\d+:\d+(?:[.:]\d+)?\]\s*)+)(.*)', raw)
        if not stamps:
            continue
        words = re.sub(r'<\d+:\d+(?:[.:]\d+)?>', ' ', stamps[2]).split()
        for m, s in re.findall(r'\[(\d+):(\d+(?:[.:]\d+)?)\]', stamps[1]):
            lines.append((int(m) * 60 + float(s.replace(':', '.')), words))
    return sorted(((max(0.0, t - offset), w) for t, w in lines), key=lambda l: l[0])


def letters(word):
    """A word as the aligner spells it: A to Z and the apostrophe. Empty when it has neither."""
    plain = unicodedata.normalize('NFKD', word.replace('\u2019', "'")).encode('ascii', 'ignore').decode()
    return re.sub(r"[^A-Z']", '', plain.upper()).strip("'")


def usable(lines):
    """Enough timed lines, in an alphabet the English aligner can spell."""
    words = [w for _, ws in lines for w in ws]
    return sum(1 for _, ws in lines if ws) >= 8 and sum(1 for w in words if letters(w)) >= 0.9 * len(words)


# ── Timing ───────────────────────────────────────────────────────────────────

def windows(lines, length):
    """Where to look for each line's words: from a little before it to a little into the next."""
    out = []
    for i, (t, words) in enumerate(lines):
        if not words:
            continue
        after = next((u for u, _ in lines[i + 1:] if u > t), length)
        out.append((max(0.0, t - 0.7), min(length, after + 0.5, t + 20), words))
    return out


def voice_end(loud, start, end, limit):
    """When a word stops being sung. The aligner only knows where its last letter begins, so
    follow the voice from there: a held note stays loud, a pause does not. Dips under 60 ms are
    part of the note. `loud` is the voice's loudness every HOP seconds."""
    a, b, stop = int(start / HOP), max(int(end / HOP), int(start / HOP) + 5), int(limit / HOP)
    said = sorted(loud[a:b])
    if not said:
        return min(end, limit)
    floor = 0.12 * said[int(0.9 * (len(said) - 1))]
    last, i = b, b
    while i < min(stop, len(loud)) and i - last <= 6:
        if loud[i] > floor:
            last = i + 1
        i += 1
    return max(start + 0.05, min(last * HOP, limit))


def align_line(emission, words, spell):
    """[(start, end)] in seconds from the emission's start, and how sure it is (0 to 1); None
    when the line can't be timed. Words with no letters share the gap around them."""
    import torch, torchaudio.functional as F
    spelled = [[spell[c] for c in letters(w)] for w in words]
    tokens = [t for s in spelled for t in s]
    if not tokens or emission.shape[0] < len(tokens) + sum(a == b for a, b in zip(tokens, tokens[1:])):
        return None
    path, scores = F.forced_align(emission[None], torch.tensor([tokens], dtype=torch.int32), blank=0)
    spans = F.merge_tokens(path[0], scores[0].exp())
    times, at = [], 0
    for s in spelled:
        own = spans[at:at + len(s)]
        at += len(s)
        times.append([own[0].start * FRAME, own[-1].end * FRAME] if own else None)
    for i, t in enumerate(times):
        if t is None:
            before = times[i - 1][1] if i else next(x for x in times if x)[0]
            after = next((x[0] for x in times[i + 1:] if x), before + 0.2)
            times[i] = [before, max(before, after)]
    return times, sum(s.score for s in spans) / len(spans)


def time_lines(voice, lines, listen, spell):
    """Every line as {start, end, words: [[text, start, end]] or None, text, score}."""
    import torch
    n = int(RATE * HOP)
    loud = voice[:len(voice) // n * n].reshape(-1, n).pow(2).mean(1).sqrt().tolist()
    length = len(voice) / RATE
    out = []
    for a, b, words in windows(lines, length):
        piece = voice[int(a * RATE):int(b * RATE)]
        got = align_line(listen(piece), words, spell) if len(piece) > RATE // 2 else None
        out.append({'text': ' '.join(words), 'start': min(a + 0.7, b), 'end': b, 'score': 0,
                    'words': None if got is None else [[w, a + s, a + e] for w, (s, e) in zip(words, got[0])]})
        if got:
            out[-1]['score'] = round(float(got[1]), 3)
    # Ends last, since a word can be held until the next one starts, in this line or the next.
    timed = [w for l in out if l['words'] for w in l['words']]
    for w, after in zip(timed, timed[1:] + [None]):
        limit = max(w[1] + 0.05, after[1]) if after else length
        w[2] = voice_end(loud, w[1], min(w[2], limit), limit)
    for l in out:
        if l['words']:
            l['start'], l['end'] = l['words'][0][1], l['words'][-1][2]
    return out


def ttml(lines):
    """The lyrics editor's format, which the plugin keeps in .slrc files."""
    def at(s):
        ms = round(s * 1000)
        return f'{ms // 60000:02d}:{ms // 1000 % 60:02d}.{ms % 1000:03d}'
    body = []
    for l in lines:
        inside = escape(l['text']) if not l['words'] else ' '.join(
            f'<span begin="{at(s)}" end="{at(e)}">{escape(w)}</span>' for w, s, e in l['words'])
        body.append(f'<p begin="{at(l["start"])}" end="{at(l["end"])}" ttm:agent="v1">{inside}</p>')
    return ('<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">'
            '<head><metadata><ttm:agent type="person" xml:id="v1"/>'
            "<ttm:desc>Timed by Cascade's auto-timing trial</ttm:desc></metadata></head>"
            '<body><div>' + ''.join(body) + '</div></body></tt>\n')


# ── The models ───────────────────────────────────────────────────────────────

def decode(path):
    """The song as 44.1 kHz stereo floats, through ffmpeg."""
    import torch
    raw = subprocess.run(['ffmpeg', '-v', 'error', '-i', str(path), '-map', '0:a:0', '-ac', '2', '-ar', '44100', '-f', 'f32le', '-'],
                         stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, check=True).stdout
    return torch.frombuffer(bytearray(raw), dtype=torch.float32).reshape(-1, 2).T


def load_models():
    """(singing only, what is being said, the aligner's alphabet). Downloaded on first use."""
    import torch, torchaudio
    from demucs.apply import apply_model
    from demucs.pretrained import get_model
    split = get_model('htdemucs').eval()
    kind = torchaudio.pipelines.WAV2VEC2_ASR_BASE_960H
    hear = kind.get_model().eval()

    def voice(mix):
        mean, std = mix.mean(), mix.std() + 1e-8
        stems = apply_model(split, ((mix - mean) / std)[None], split=True, overlap=0.25, shifts=0)[0]
        solo = (stems[split.sources.index('vocals')] * std + mean).mean(0, keepdim=True)
        return torchaudio.functional.resample(solo, 44100, RATE)[0]

    def listen(piece):
        return torch.log_softmax(hear(piece[None])[0][0], -1)

    return voice, listen, {c: i for i, c in enumerate(kind.get_labels())}


# ── Commands ─────────────────────────────────────────────────────────────────

def tags(path):
    got = subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'format_tags:stream_tags', '-of', 'json', str(path)],
                         stdin=subprocess.DEVNULL, capture_output=True, text=True)
    data = json.loads(got.stdout or '{}')
    found = {}
    for part in [*data.get('streams', []), data.get('format', {})]:
        found |= {k.lower(): v for k, v in part.get('tags', {}).items()}
    return found


def pick(args):
    songs = []
    for folder, _, files in os.walk(args.music):
        for name in files:
            p = Path(folder, name)
            lrc = p.with_suffix('.lrc')
            if p.suffix.lower() in AUDIO and not p.with_suffix('.slrc').exists() and lrc.exists():
                songs.append(p)
    print(f'{len(songs)} songs have an .lrc and no .slrc.')
    random.Random(args.seed).shuffle(songs)
    # A round per genre, never an artist twice, so 20 songs are 20 different problems.
    genres, artists, looked = {}, set(), 0
    for p in songs:
        if looked >= 400 or sum(map(len, genres.values())) >= args.count * 6:
            break
        if not usable(parse_lrc(p.with_suffix('.lrc').read_text('utf-8', 'replace'))):
            continue
        looked += 1
        t = tags(p)
        artist = (t.get('album_artist') or t.get('artist') or str(p.parent)).lower()
        if artist not in artists:
            artists.add(artist)
            genres.setdefault((t.get('genre') or '?').split(';')[0].strip().lower(), []).append(p)
    chosen = []
    while len(chosen) < args.count and any(genres.values()):
        for g in list(genres):
            if genres[g] and len(chosen) < args.count:
                chosen.append(genres[g].pop())
    if not chosen:
        sys.exit('No song to try: it needs .lrc files with line times, in a Latin alphabet, beside songs with no .slrc.')
    if args.list.exists() and not args.force:
        sys.exit(f'{args.list} is already there. Edit it, or add --force to pick again.')
    args.list.write_text('# One song per line. Swap in songs you know well.\n' + ''.join(f'{p}\n' for p in chosen), 'utf-8')
    print(f'Wrote {len(chosen)} to {args.list}. Swap any you like, then: python3 trial.py time')


def time_songs(args):
    if not args.list.exists():
        sys.exit('Pick the songs first: python3 trial.py pick /path/to/music')
    paths = [Path(l.strip()) for l in args.list.read_text('utf-8').splitlines() if l.strip() and not l.startswith('#')]
    args.out.mkdir(exist_ok=True)
    record = args.out / 'songs.json'
    done = {s['path']: s for s in json.loads(record.read_text('utf-8'))} if record.exists() else {}
    import torch
    torch.set_grad_enabled(False)
    if args.threads:
        torch.set_num_threads(args.threads)
    models, songs = None, []
    for i, p in enumerate(paths, 1):
        if (old := done.get(str(p))) and (args.out / f"{old['n']:02d}.ttml").exists() and old['n'] == i:
            songs.append(old)
            continue
        try:
            lines = parse_lrc(p.with_suffix('.lrc').read_text('utf-8', 'replace'))
            if not usable(lines):
                raise ValueError('its .lrc has too few timed lines, or words the English aligner cannot spell')
            models = models or load_models()
            began = time.time()
            solo, listen, spell = models
            timed = time_lines(solo(decode(p)), lines, listen, spell)
            took = round(time.time() - began)
            subprocess.run(['ffmpeg', '-y', '-v', 'error', '-i', str(p), '-map', '0:a:0', '-c:a', 'aac', '-b:a', '128k', str(args.out / f'{i:02d}.m4a')],
                           stdin=subprocess.DEVNULL, check=True)
        except Exception as e:  # one bad file must not end the run
            print(f'{i:2}  SKIPPED {p.name}: {e}')
            continue
        (args.out / f'{i:02d}.ttml').write_text(ttml(timed), 'utf-8')
        words = [w for l in timed for w in l['words'] or []]
        songs.append({'n': i, 'path': str(p), 'name': p.stem, 'seconds': took, 'score': round(sum(l['score'] for l in timed) / len(timed), 3),
                      'untimed': sum(1 for l in timed if not l['words']), 'held': sum(e - s >= 1 for _, s, e in words), 'lines': timed})
        print(f'{i:2}  {took:4} s  {p.name}')
        save_record(args.out, songs + [s for s in done.values() if s['n'] > i])
    save_record(args.out, songs)
    print(f'\nDone. Open {args.out / "judge.html"} (copy the whole folder if this machine has no screen).')


def save_record(out, songs):
    text = json.dumps(songs, ensure_ascii=False)
    (out / 'songs.json').write_text(text, 'utf-8')
    (out / 'songs.js').write_text('const SONGS = ' + text.replace('<', '\\u003c') + '\n', 'utf-8')
    shutil.copy(HERE / 'judge.html', out / 'judge.html')


def write(args):
    songs = json.loads((args.out / 'songs.json').read_text('utf-8'))
    log = args.out / 'written.json'
    written = json.loads(log.read_text('utf-8')) if log.exists() else {}
    for s in songs:
        if args.numbers and s['n'] not in args.numbers:
            continue
        target = Path(s['path']).with_suffix('.slrc')
        data = (args.out / f"{s['n']:02d}.ttml").read_bytes()
        try:
            with open(target, 'xb') as f:  # x: fails when the file is there, whoever made it
                f.write(data)
        except FileExistsError:
            print(f'left alone, already there: {target}')
            continue
        except OSError as e:
            print(f'could not write {target}: {e.strerror}')
            continue
        written[str(target)] = hashlib.sha256(data).hexdigest()
        log.write_text(json.dumps(written, indent=1), 'utf-8')
        print(f'wrote {target}')


def undo(args):
    log = args.out / 'written.json'
    written = json.loads(log.read_text('utf-8')) if log.exists() else {}
    for name, digest in list(written.items()):
        p = Path(name)
        if p.exists() and hashlib.sha256(p.read_bytes()).hexdigest() != digest:
            print(f'kept, someone edited it since: {p}')
        elif p.exists():
            p.unlink()
            print(f'removed {p}')
        del written[name]
    if log.exists():
        log.write_text(json.dumps(written, indent=1), 'utf-8')


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--out', type=Path, default=HERE / 'out', help='where the results go')
    ap.add_argument('--list', type=Path, default=HERE / 'songs.txt', help='the songs to try')
    sub = ap.add_subparsers(required=True)
    p = sub.add_parser('pick')
    p.add_argument('music', type=Path)
    p.add_argument('--count', type=int, default=20)
    p.add_argument('--seed', type=int, default=1)
    p.add_argument('--force', action='store_true', help='replace songs.txt')
    p.set_defaults(run=pick)
    p = sub.add_parser('time')
    p.add_argument('--threads', type=int, default=0, help='CPU threads to use, to leave some for Jellyfin')
    p.set_defaults(run=time_songs)
    p = sub.add_parser('write')
    p.add_argument('numbers', type=int, nargs='*', help='only these songs')
    p.set_defaults(run=write)
    p = sub.add_parser('undo')
    p.set_defaults(run=undo)
    args = ap.parse_args(argv)
    args.run(args)


if __name__ == '__main__':
    main()
