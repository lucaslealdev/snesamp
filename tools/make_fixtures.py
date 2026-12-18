#!/usr/bin/env python3
"""Gera os WAVs sinteticos e o BRR de teste (etapa 1.1). Sem material com direitos autorais.
Uso: python3 tools/make_fixtures.py"""
import os, subprocess, sys, wave
import numpy as np

S = os.path.expanduser("~/.claude/plugins/marketplaces/snes-skillset/plugins/snes-musica/skills/snes-musica/scripts")
OUT = os.path.join(os.path.dirname(__file__), "..", "tests", "fixtures")
os.makedirs(OUT, exist_ok=True)
FS = 32000

def wav(name, x):
    x = np.clip(np.round(x * 32767), -32768, 32767).astype("<i2")
    with wave.open(os.path.join(OUT, name), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(FS); w.writeframes(x.tobytes())

t = np.arange(FS * 10) / FS
wav("sine1k.wav", 0.6 * np.sin(2 * np.pi * 1000 * t))
# varredura logaritmica 100 Hz - 15 kHz, 10 s
f0, f1, T = 100.0, 15000.0, 10.0
k = np.log(f1 / f0)
wav("sweep.wav", 0.6 * np.sin(2 * np.pi * f0 * T / k * (np.exp(t / T * k) - 1)))

# "musica" sintetica de 30 s: arpejo + baixo + percussao de ruido (determinista)
rng = np.random.default_rng(1)
n = FS * 30
m = np.zeros(n)
bpm = 120; step = int(FS * 60 / bpm / 4)
scale = [0, 3, 7, 10, 12, 15, 19, 22]
for i in range(n // step):
    note = 220 * 2 ** ((scale[(i * 3) % 8] + (0 if (i // 32) % 2 == 0 else 5)) / 12)
    tt = np.arange(step * 3) / FS
    env = np.exp(-tt * 6)
    v = sum(np.sin(2 * np.pi * note * h * tt) / h for h in (1, 2, 3, 4)) * env * 0.18
    seg = m[i * step:i * step + len(v)]
    seg += v[:len(seg)]
    if i % 4 == 0:
        tt = np.arange(step) / FS
        b = np.sin(2 * np.pi * 55 * tt * (1 + 2 * np.exp(-tt * 30))) * np.exp(-tt * 8) * 0.5
        m[i * step:i * step + step] += b[:len(m[i * step:i * step + step])]
    if i % 4 == 2:
        tt = np.arange(step) / FS
        h = rng.standard_normal(step) * np.exp(-tt * 40) * 0.15
        m[i * step:i * step + step] += h[:len(m[i * step:i * step + step])]
wav("musica30s.wav", m / max(1e-9, np.abs(m).max()) * 0.8)

for nome, rate in (("sine1k", 32000), ("sweep", 32000), ("musica30s", 32000), ("musica30s_16k", 16000), ("musica30s_8k", 8000)):
    src = nome.replace("_16k", "").replace("_8k", "")
    r = subprocess.run([sys.executable, f"{S}/brr.py", "enc", f"{OUT}/{src}.wav", f"{OUT}/{nome}.brr",
                        "--rate", str(rate), "--lim", "32000"], capture_output=True, text=True)
    print(nome, r.stdout.strip().splitlines()[-1:] or r.stderr[-200:])
