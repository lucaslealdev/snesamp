#!/usr/bin/env python3
"""Recalcula complemento/checksum do cabecalho SNES. Uso: fix_checksum.py rom.sfc HEADER_OFFSET (arquivo, ex.: 0xFFC0).
Mesma conta do site (etapa 4.9): soma de todos os bytes mod 65536; ROM em potencia de 2."""
import sys

def fix(r, h):
    """r: bytearray da ROM (modificado). Retorna (checksum, complemento)."""
    assert len(r) & (len(r) - 1) == 0, "tamanho nao e potencia de 2"
    r[h + 0x1C:h + 0x20] = b"\xFF\xFF\x00\x00"
    s = sum(r) & 0xFFFF
    c = s ^ 0xFFFF
    r[h + 0x1C:h + 0x20] = bytes([c & 255, c >> 8, s & 255, s >> 8])
    return s, c

if __name__ == "__main__":
    p, h = sys.argv[1], int(sys.argv[2], 0)
    r = bytearray(open(p, "rb").read())
    s, c = fix(r, h)
    open(p, "wb").write(r)
    print(f"checksum {s:04X} complemento {c:04X}")
