#!/usr/bin/env python3
"""Empacota um .brr no layout de bancos da ROM: 7281 blocos (65529 B) por banco de 64 KB, nenhum bloco cruza banco.
Uso: pack_brr.py entrada.brr saida.bin saida.inc
O .inc define TRACK_BLOCKS (total), TRACK_PITCH e TRACK_END_BANK/TRACK_END_LO (posicao logo apos o ultimo bloco)."""
import json, sys
BLK, PER_BANK = 9, 7281

def pack(data):
    assert len(data) % BLK == 0
    out = bytearray()
    for i in range(0, len(data), BLK * PER_BANK):
        chunk = data[i:i + BLK * PER_BANK]
        out += chunk + b"\xFF" * (65536 - len(chunk))
    return bytes(out)

if __name__ == "__main__":
    src, dst, inc = sys.argv[1:4]
    data = open(src, "rb").read()
    meta = json.load(open(src + ".json"))
    n = len(data) // BLK
    open(dst, "wb").write(pack(data))
    bank, lo = divmod(n, PER_BANK)
    lo *= BLK
    if lo == 0 and n:      # terminou exatamente no fim de um banco
        pass
    with open(inc, "w") as f:
        f.write(f"TRACK_BLOCKS = {n}\nTRACK_PITCH = ${meta['pitch']:04X}\nTRACK_END_BANK = {bank}\nTRACK_END_LO = ${lo:04X}\n")
    print(f"{n} blocos, pitch ${meta['pitch']:04X}, {len(data)} B em {-(-n // PER_BANK)} banco(s)")
