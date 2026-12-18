#!/usr/bin/env python3
"""Confere a integridade do anel num dump da ARAM: cada slot deve conter um bloco da faixa de origem
(cabecalho sem END|LOOP), em ordem crescente, com uma unica quebra (no ponteiro de escrita).
Uso: check_ring.py aram.bin faixa.brr [ring_start=0x600] [ring_blocks=1600]"""
import sys
aram = open(sys.argv[1], "rb").read()
src = open(sys.argv[2], "rb").read()
R0 = int(sys.argv[3], 0) if len(sys.argv) > 3 else 0x600
NB = int(sys.argv[4], 0) if len(sys.argv) > 4 else 1600
N = len(src) // 9
idx = {}
for i in range(N):
    b = src[i * 9:i * 9 + 9]
    idx.setdefault((b[0] & 0xFC,) + tuple(b[1:]), []).append(i)
seq, bad = [], 0
for k in range(NB):
    b = aram[R0 + k * 9:R0 + k * 9 + 9]
    key = (b[0] & 0xFC,) + tuple(b[1:])
    hit = idx.get(key)
    if k == NB - 1 and (b[0] & 3) != 3:
        print("ultimo bloco do anel sem END|LOOP"); bad += 1
    if k < NB - 1 and (b[0] & 3) != 0:
        print(f"slot {k} com flags {b[0]&3}"); bad += 1
    seq.append(hit)
# sequencia: slot k deve ser (s0 + k) mod N exceto na quebra
def ok_step(a, b):
    if not a or not b:
        return True          # slot sem correspondencia = bloco em escrita no instante do dump (curinga)
    return any((x + 1) % N == y for x in a for y in b)
breaks = [k for k in range(1, NB) if not ok_step(seq[k-1], seq[k])]
unk = sum(1 for s in seq if not s)
print(f"slots sem correspondencia na origem: {unk}; quebras de sequencia: {breaks}")
good = unk <= 1 and len(breaks) <= 1 and bad == 0
print("ANEL OK" if good else "ANEL COM PROBLEMA")
sys.exit(0 if good else 1)
