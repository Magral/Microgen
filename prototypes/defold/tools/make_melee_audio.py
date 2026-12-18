"""Синтез короткого удара по упругой мембране, без внешних семплов."""
import math
from pathlib import Path
import random
import struct
import wave

rate = 44100
rng = random.Random(57)
frames = bytearray()
for i in range(round(rate * .19)):
    t = i / rate
    onset = min(1, t / .001)
    phase = 2 * math.pi * (79 * t + 2.45 * (1 - math.exp(-62 * t)))
    body = math.sin(phase) * math.exp(-24 * t)
    click = rng.uniform(-1, 1) * math.exp(-145 * t)
    snap = math.sin(phase * 3.2) * math.exp(-55 * t)
    value = onset * min(1, (.19 - t) / .025) * (.47 * body + .22 * click + .12 * snap)
    frames.extend(struct.pack("<h", round(value * 32767)))
with wave.open(str(Path(__file__).resolve().parents[1] / "main/audio/melee.wav"), "wb") as out:
    out.setparams((1, 2, rate, 0, "NONE", "NONE"))
    out.writeframes(frames)
