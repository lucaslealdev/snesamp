#!/usr/bin/env python3
"""Le a tabela de uma ROM gerada (JS ou Python): imprime as faixas e, com --expected, o texto esperado na tela;
com --brr0 arq grava os blocos da faixa 0 (para tools/check_ring.py). Uso: rom_info.py rom.sfc manifest.json [--expected f] [--brr0 f]"""
import json, sys, os
sys.path.insert(0, os.path.dirname(__file__))
from inject_table import read_tracks, screen_lines
rom, man = open(sys.argv[1], "rb").read(), json.load(open(sys.argv[2]))
tr = read_tracks(rom, man)
for i, t in enumerate(tr):
    print(f"{i+1}: {t['title']!r} pitch=${t['pitch']:04X} {t['duration_s']}s blocos={t['n_blocks']} inicio=${t['addr']:06X} espectro={t['spec_frames']} quadros em ${t['spec_addr']:06X}")
if "--expected" in sys.argv:
    L = screen_lines(tr)
    open(sys.argv[sys.argv.index("--expected") + 1], "w", encoding="latin-1").write("\n".join(f"{r}:{L[r]}" for r in sorted(L)) + "\n")
if "--brr0" in sys.argv:
    open(sys.argv[sys.argv.index("--brr0") + 1], "wb").write(tr[0]["brr"])
if "--brr" in sys.argv:                        # --brr N arquivo: blocos da faixa N
    k = sys.argv.index("--brr")
    open(sys.argv[k + 2], "wb").write(tr[int(sys.argv[k + 1])]["brr"])
