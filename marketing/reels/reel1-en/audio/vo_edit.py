# /// script
# dependencies = ["numpy", "soundfile"]
# ///
# Cut the VO take into phrases at silences and place each phrase onset on the 120 bpm grid.
import json, numpy as np, soundfile as sf
from pathlib import Path
H = Path(__file__).parent
x, sr = sf.read(H / 'vo/will_take2.wav')
# nominal phrase spans (s) from the take's word timing; refined to the quietest point nearby
SPANS = [(0.00, 2.04), (2.55, 5.69), (6.13, 8.59), (8.98, 11.54), (12.05, 14.15),
         (14.76, 18.25), (18.95, 21.97)]
PLACE = [0.0, 2.5, 6.0, 9.0, 12.0, 14.5, 18.5]   # speech onset times in the film (s)
win = int(0.01 * sr)
rms = np.sqrt(np.convolve(x ** 2, np.ones(win) / win, 'same'))
def onset(t):  # first sample after t-0.15 where level exceeds -40 dBFS
    a = int(max(0, t - 0.15) * sr); th = 10 ** (-40 / 20)
    i = a + int(np.argmax(rms[a:] > th)); return i
def offset(t, nxt):  # last loud sample before the next phrase, plus a short tail
    b = min(len(x), int(min(nxt - 0.05, t + 0.35) * sr)); th = 10 ** (-45 / 20)
    seg = rms[int(t * sr) - win:b]; idx = np.nonzero(seg > th)[0]
    return int(t * sr) - win + (idx[-1] if len(idx) else 0) + int(0.06 * sr)
DUR = 23.0
out = np.zeros(int(DUR * sr))
placed = []
for k, ((s, e), p) in enumerate(zip(SPANS, PLACE)):
    nxt = SPANS[k + 1][0] if k + 1 < len(SPANS) else len(x) / sr + 1.0
    i0 = max(0, onset(s) - int(0.02 * sr)); i1 = min(offset(e, nxt), len(x))
    seg = x[i0:i1].copy()
    f = int(0.008 * sr); seg[:f] *= np.linspace(0, 1, f); seg[-f * 3:] *= np.linspace(1, 0, f * 3)
    j0 = int(p * sr) - int(0.02 * sr)
    j0 = max(0, j0)
    out[j0:j0 + len(seg)] += seg[:len(out) - j0]
    placed.append({'phrase': k + 1, 'src': [round(i0 / sr, 3), round(i1 / sr, 3)], 'start': round(j0 / sr, 3), 'end': round((j0 + len(seg)) / sr, 3)})
for a, b in zip(placed, placed[1:]):
    gap = b['start'] - a['end']
    print(f"P{a['phrase']} {a['start']:6.2f}-{a['end']:6.2f}   gap to next {gap:+.2f}s")
print(f"P{placed[-1]['phrase']} {placed[-1]['start']:6.2f}-{placed[-1]['end']:6.2f}")
sf.write(H / 'vo.wav', np.stack([out, out], 1), sr, subtype='PCM_24')
json.dump(placed, open(H / 'vo_phrases.json', 'w'), indent=1)
