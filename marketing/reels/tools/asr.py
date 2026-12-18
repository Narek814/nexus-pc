# Whisper check for reel voice-overs: prints phrases with times. Model small.en (EN); use "small" + language="ru" for RU.
# /// script
# dependencies = ["faster-whisper", "soundfile", "numpy"]
# ///
import sys, soundfile as sf, numpy as np
from faster_whisper import WhisperModel
a, sr = sf.read(sys.argv[1], dtype='float32'); assert sr == 16000
m = WhisperModel("small.en", device="cpu", compute_type="int8")
segs, _ = m.transcribe(a, word_timestamps=True, language="en")
for s in segs:
    print(f"{s.start:6.2f}-{s.end:6.2f} {s.text}")
