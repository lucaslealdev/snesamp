#!/usr/bin/env python3
"""Gera manifest.json a partir do mapa de rotulos do ld65 (-Ln). Uso: make_manifest.py labels.txt saida.json variante
O gerador (JS) nao tem endereco escrito a mao: tudo vem daqui (PLANO.md secao 3.3)."""
import json, os, re, sys
labels, out, variant = sys.argv[1:4]
L = {m.group(2): int(m.group(1), 16) for m in re.finditer(r"al (\w+) \.(\w+)", open(labels).read())}
CPU_BASE = 0xC00000
# regions: trechos do arquivo onde o gerador pode por audio (fim exclusivo). ExHiROM: $C1-$FF e $41-$7D ($40 = cabecalho,
# $7E/$7F = WRAM). cpuOf: como converter deslocamento do arquivo em endereco da CPU (ver web/js/rom.js cpuAddr).
cfg = {"hirom4": dict(romSize=4 << 20, headerOffset=0xFFC0, codeBankOffset=0, dataStart=0x10000, regions=[[0x10000, 0x400000]]),
       "exhirom8": dict(romSize=8 << 20, headerOffset=0x40FFC0, codeBankOffset=0, dataStart=0x10000,
                        regions=[[0x10000, 0x400000], [0x410000, 0x7E0000]])}[variant]
m = dict(variant=variant, **cfg, cpuBase=CPU_BASE,
         infoBlock=L["track_info"] - CPU_BASE, trackTable=L["track_table"] - CPU_BASE, titleTable=L["title_table"] - CPU_BASE,
         fontOffset=L["font"] - CPU_BASE, fontSize=L["font_end"] - L["font"],
         maxTracks=99, recordSize=24, titleSize=32, blocksPerBank=7281, blockSize=9, bankSize=65536)
json.dump(m, open(out, "w"), indent=1)
print(f"{out}: trackTable=0x{m['trackTable']:X} titleTable=0x{m['titleTable']:X} infoBlock=0x{m['infoBlock']:X}")
