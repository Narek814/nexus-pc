# /// script
# dependencies = ["numpy", "soundfile"]
# ///
# Voice-over for an engine reel. Run from marketing/reels.
#   uv run engine/vo.py build/<id>-<lang> split <take.wav> <words.json>
#        cut the take into its phrases on the word timestamps -> audio/vo/phrase_N.wav + audio/vo_split.json
#   node engine/build.mjs <episode> --lang <lang>             stretches scenes to fit the phrases
#   uv run engine/vo.py build/<id>-<lang> place               put each phrase on its scene start -> audio/vo.wav
import json, re, sys
from pathlib import Path
import numpy as np, soundfile as sf

d = Path(sys.argv[1]); mode = sys.argv[2]
tl = json.loads((d / 'timeline.json').read_text())
vo = d / 'audio' / 'vo'; vo.mkdir(parents=True, exist_ok=True)

if mode == 'split':
    # Cut on word timestamps (ElevenLabs returns them with the take: list of {text, start, end}).
    # Silence alone is not enough: a narrator's pause between phrases can be shorter than one inside a phrase.
    x, sr = sf.read(sys.argv[3])
    if x.ndim > 1: x = x.mean(1)
    words = [w for w in json.loads(Path(sys.argv[4]).read_text()) if w.get('type', 'word') == 'word']
    key = lambda t: re.sub(r'[^\w]', '', t.lower())
    groups, i = [], 0
    for s in tl['say']:
        want, got, g = key(s['text']), '', []
        while i < len(words) and len(got) < len(want):
            got += key(words[i]['text']); g.append(words[i]); i += 1
        if got != want: sys.exit(f'words do not match phrase {len(groups) + 1}: {got!r} vs {want!r}')
        groups.append(g)
    if i != len(words): sys.exit(f'{len(words) - i} words left over after the last phrase')
    win = int(0.01 * sr)
    rms = np.sqrt(np.convolve(x ** 2, np.ones(win) / win, 'same'))
    def quietest(t0, t1):  # sample with the least energy between two times
        j0, j1 = int(t0 * sr), max(int(t0 * sr) + 1, int(t1 * sr))
        return j0 + int(np.argmin(rms[j0:j1]))
    n = len(groups)
    cuts = [0] + [quietest(groups[k][-1]['end'], groups[k + 1][0]['start']) for k in range(n - 1)] + [len(x)]
    out = []
    for k, g in enumerate(groups):
        s0 = max(cuts[k], int((g[0]['start'] - 0.03) * sr))
        s1 = min(cuts[k + 1], int((g[-1]['end'] + 0.15) * sr))
        seg = x[s0:s1].copy(); f = int(0.006 * sr)
        seg[:f] *= np.linspace(0, 1, f); seg[-4 * f:] *= np.linspace(1, 0, 4 * f)
        sf.write(vo / f'phrase_{k + 1}.wav', seg, sr, subtype='PCM_24')
        out.append({'phrase': k + 1, 'src': [round(s0 / sr, 3), round(s1 / sr, 3)], 'dur': round(len(seg) / sr, 3), 'text': tl['say'][k]['text'],
                    'words': [[w['text'], round(w['start'] - s0 / sr, 3), round(w['end'] - s0 / sr, 3)] for w in g]})
        print(f"P{k + 1} {len(seg) / sr:5.2f}s  {tl['say'][k]['text']}")
    (d / 'audio' / 'vo_split.json').write_text(json.dumps(out, indent=1, ensure_ascii=False))

elif mode == 'place':
    split = json.loads((d / 'audio' / 'vo_split.json').read_text())
    sr = sf.info(vo / 'phrase_1.wav').samplerate
    out = np.zeros(int(tl['duration'] * sr))
    for k, (p, s) in enumerate(zip(split, tl['say'])):
        seg, _ = sf.read(vo / f"phrase_{k + 1}.wav")
        j0 = int(s['at'] * sr)
        end = min(len(out), j0 + len(seg)); out[j0:end] += seg[:end - j0]
        nxt = tl['say'][k + 1]['at'] if k + 1 < len(tl['say']) else tl['duration']
        print(f"P{k + 1} {s['at']:6.2f}-{s['at'] + len(seg) / sr:6.2f}  room {nxt - s['at'] - len(seg) / sr:+.2f}s")
    sf.write(d / 'audio' / 'vo.wav', np.stack([out, out], 1), sr, subtype='PCM_24')
else:
    sys.exit('mode: split | place')
