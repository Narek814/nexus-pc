# /// script
# dependencies = ["numpy", "soundfile"]
# ///
# Voice-over for an engine reel. Run from marketing/reels.
#   uv run engine/vo.py build/<id>-<lang> split <take.wav>   cut the take into its phrases at the longest
#                                                            silences -> audio/vo/phrase_N.wav + audio/vo_split.json
#   node engine/build.mjs <episode> --lang <lang>             stretches scenes to fit the phrases
#   uv run engine/vo.py build/<id>-<lang> place               put each phrase on its scene start -> audio/vo.wav
import json, sys
from pathlib import Path
import numpy as np, soundfile as sf

d = Path(sys.argv[1]); mode = sys.argv[2]
tl = json.loads((d / 'timeline.json').read_text())
vo = d / 'audio' / 'vo'; vo.mkdir(parents=True, exist_ok=True)

if mode == 'split':
    x, sr = sf.read(sys.argv[3])
    if x.ndim > 1: x = x.mean(1)
    n = len(tl['say'])
    win = int(0.01 * sr)
    rms = np.sqrt(np.convolve(x ** 2, np.ones(win) / win, 'same'))
    loud = rms > 10 ** (-42 / 20)
    idx = np.nonzero(loud)[0]
    a, b = idx[0], idx[-1]
    # silent runs inside the speech, longest first
    runs, i = [], a
    while i < b:
        if not loud[i]:
            j = i
            while j < b and not loud[j]: j += 1
            runs.append((j - i, i, j)); i = j
        else: i += 1
    cuts = sorted(sorted(runs, reverse=True)[:n - 1], key=lambda r: r[1])
    if len(cuts) < n - 1: sys.exit(f'only {len(cuts) + 1} phrases found, expected {n}')
    bounds = [a] + [c for r in cuts for c in (r[1], r[2])] + [b]
    out = []
    for k in range(n):
        s0 = max(0, bounds[2 * k] - int(0.02 * sr)); s1 = min(len(x), bounds[2 * k + 1] + int(0.06 * sr))
        seg = x[s0:s1].copy(); f = int(0.008 * sr)
        seg[:f] *= np.linspace(0, 1, f); seg[-3 * f:] *= np.linspace(1, 0, 3 * f)
        sf.write(vo / f'phrase_{k + 1}.wav', seg, sr, subtype='PCM_24')
        out.append({'phrase': k + 1, 'src': [round(s0 / sr, 3), round(s1 / sr, 3)], 'dur': round(len(seg) / sr, 3), 'text': tl['say'][k]['text']})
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
