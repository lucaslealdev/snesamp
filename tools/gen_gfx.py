#!/usr/bin/env python3
"""Gera os graficos do ROM no build: fonte 2 bpp (rom/gfx/font8x8_basic.h, dominio publico, D. Hepper / IBM VGA) e paleta.
Uso: gen_gfx.py saida_dir. Tiles 0..95 = ASCII 0x20..0x7F (tile = caractere - 32); pixel = cor 1 do BG3."""
import os, re, struct, sys
out = sys.argv[1]
os.makedirs(out, exist_ok=True)
src = open(os.path.join(os.path.dirname(__file__), "..", "rom", "gfx", "font8x8_basic.h")).read()
rows = [[int(v, 16) for v in m.group(1).split(",")] for m in re.finditer(r"\{\s*((?:0x[0-9a-fA-F]{2}\s*,?\s*){8})\}", src)]
assert len(rows) == 128, len(rows)

def rev(b):                       # a fonte tem o pixel da esquerda no bit 0; o SNES quer no bit 7
    return int(f"{b:08b}"[::-1], 2)

font = b"".join(bytes(x for r in rows[c] for x in (rev(r), 0)) for c in range(0x20, 0x80))
assert len(font) == 96 * 16
# BG3 usa a paleta 1 (CGRAM 4-7): 5 = branco (texto), 6 = laranja, 7 = verde. CGRAM[0] = fundo azul escuro.
pal = struct.pack("<8H", 0x2000, 0, 0, 0, 0, 0x7FFF, 0x021F, 0x03E0)
open(os.path.join(out, "font.bin"), "wb").write(font)
open(os.path.join(out, "palette.bin"), "wb").write(pal)
