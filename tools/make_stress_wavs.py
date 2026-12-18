#!/usr/bin/env python3
"""WAVs sinteticos da etapa 9 (na pasta atual): silencio de 10 s, so grave (40 + 60 Hz) de 10 s e 30 tons de 3 s (m01..m30)."""
import numpy as np, wave
def w(name, x, fs=32000):
    x = np.clip(np.round(x * 32767), -32768, 32767).astype("<i2")
    with wave.open(name, "wb") as f:
        f.setnchannels(1); f.setsampwidth(2); f.setframerate(fs); f.writeframes(x.tobytes())
t = np.arange(32000 * 10) / 32000
w("silencio.wav", np.zeros(len(t)))
w("so grave 40 Hz.wav", 0.7 * np.sin(2 * np.pi * 40 * t) + 0.2 * np.sin(2 * np.pi * 60 * t))
for i in range(30):
    tt = np.arange(32000 * 3) / 32000
    w(f"m{i + 1:02d}.wav", 0.5 * np.sin(2 * np.pi * (220 * 2 ** (i / 12)) * tt) * np.minimum(1, tt * 20))
