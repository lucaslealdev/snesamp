#!/usr/bin/env python3
"""Referencia do embaralhamento do player (rom/src/player.s build_order): Fisher-Yates com LCG de 16 bits.
seed = seed*25173 + 13849 (mod 2^16); r = (seed >> 8) & mask, com rejeicao ate r < m; depois a faixa atual vai para o inicio.
Uso: shuffle_ref.py N SEMENTE [FAIXA_ATUAL]  -> ordem separada por virgula"""
import sys
def shuffle(n, seed, cur=None):
    order = list(range(n))
    for i in range(n - 1, 0, -1):
        m = i + 1
        v = m - 1; mask = v | v >> 1; mask |= mask >> 2; mask |= mask >> 4
        while True:
            seed = (seed * 25173 + 13849) & 0xFFFF
            r = (seed >> 8) & mask
            if r < m: break
        order[i], order[r] = order[r], order[i]
    if cur is not None:
        k = order.index(cur); order[0], order[k] = order[k], order[0]
    return order
if __name__ == "__main__":
    n, seed = int(sys.argv[1]), int(sys.argv[2], 0)
    cur = int(sys.argv[3]) if len(sys.argv) > 3 else None
    print(",".join(map(str, shuffle(n, seed, cur))))
