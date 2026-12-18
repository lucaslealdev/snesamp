#!/usr/bin/env python3
"""Confere o cabecalho SNES de uma ROM HiROM/ExHiROM: tamanho, mapeamento, complemento+checksum e soma real.
Uso: verify_header.py rom.sfc [offset_cabecalho=0xFFC0]. Sai 1 se algo estiver errado."""
import sys
r = open(sys.argv[1], "rb").read()
h = int(sys.argv[2], 0) if len(sys.argv) > 2 else 0xFFC0
erros = []
mapa, tam = r[h + 0x15], r[h + 0x17]
comp, soma = r[h + 0x1C] | r[h + 0x1D] << 8, r[h + 0x1E] | r[h + 0x1F] << 8
real = sum(r) & 0xFFFF
if len(r) != 1024 << tam: erros.append(f"tamanho no cabecalho (2^{tam} KB) != arquivo ({len(r)} B)")
if mapa not in (0x21, 0x25, 0x31, 0x35): erros.append(f"mapeamento ${mapa:02X} inesperado")
if comp ^ soma != 0xFFFF: erros.append(f"complemento ${comp:04X} nao e o inverso de ${soma:04X}")
if soma != real: erros.append(f"checksum ${soma:04X} != soma dos bytes ${real:04X}")
print(f"titulo={r[h:h+21].decode('ascii', 'replace')!r} mapa=${mapa:02X} tamanho={len(r)>>10} KB checksum=${soma:04X}")
print("CABECALHO OK" if not erros else "CABECALHO COM PROBLEMA: " + "; ".join(erros))
sys.exit(1 if erros else 0)
