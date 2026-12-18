#!/usr/bin/env python3
"""Le a tabela de uma ROM gerada (JS ou Python): imprime as faixas e, com --expected, o texto esperado na tela;
com --brr0 arq grava os blocos da faixa 0 (para tools/check_ring.py). Uso: rom_info.py rom.sfc manifest.json [--expected f] [--brr0 f]"""
import json, sys, os
sys.path.insert(0, os.path.dirname(__file__))
from inject_table import read_tracks, screen_lines
rom, man = open(sys.argv[1], "rb").read(), json.load(open(sys.argv[2]))
tr = read_tracks(rom, man)
for i, t in enumerate(tr):
    print(f"{i+1}: {t['title']!r} pitch=${t['pitch']:04X} {t['duration_s']}s blocos={t['n_blocks']} espectro={t['spec_frames']} quadros")
if "--expected" in sys.argv:
    L = screen_lines(tr)
    open(sys.argv[sys.argv.index("--expected") + 1], "w").write("\n".join(f"{r}:{L[r]}" for r in sorted(L)) + "\n")
if "--brr0" in sys.argv:
    open(sys.argv[sys.argv.index("--brr0") + 1], "wb").write(tr[0]["brr"])
