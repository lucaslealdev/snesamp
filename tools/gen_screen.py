#!/usr/bin/env python3
"""Gera a tela de teste da etapa 2 (tiles 4 bpp, tilemap 32x32, paleta). Uso: gen_screen.py saida_dir
Tiles 4 bpp (BG1 do modo 1): 0 = cor 0, 1 = cor 1, 2 = cor 2, 3 = cor 3. O build e reprodutivel (sem arquivos de entrada)."""
import os, struct, sys
out = sys.argv[1]
os.makedirs(out, exist_ok=True)

def tile(c):
    p0, p1 = (0xFF if c & 1 else 0), (0xFF if c & 2 else 0)
    return bytes([p0, p1] * 8) + bytes(16)           # 4 bpp: planos 2 e 3 zerados (BG1 do modo 1)

def cell(x, y):
    if x in (0, 31) or y in (0, 27):
        return 1                                    # moldura branca
    if 4 <= y <= 7 and 2 <= x <= 29:
        return 2                                    # barra verde
    if 10 <= y <= 13 and 2 <= x <= 29:
        return 3                                    # barra laranja
    if 16 <= y <= 19 and 2 <= x <= 29:
        return 2 if x < 16 else 3                   # barra dividida
    return 0

tiles = b"".join(tile(c) for c in range(4))
tmap = b"".join(struct.pack("<H", cell(x, y)) for y in range(32) for x in range(32))
pal = struct.pack("<4H", 0x2000, 0x7FFF, 0x03E0, 0x021F)   # azul escuro, branco, verde, laranja (BGR555)
for n, d in (("tiles.bin", tiles), ("tilemap.bin", tmap), ("palette.bin", pal)):
    open(os.path.join(out, n), "wb").write(d)
