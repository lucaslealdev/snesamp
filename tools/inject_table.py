#!/usr/bin/env python3
"""Referencia em Python do alocador da ROM (o JS da etapa 4.8 deve gerar bytes identicos).
Uso: inject_table.py template.sfc manifest.json faixas.json saida.sfc [--expected tela.txt]
faixas.json: [{"title": "...", "brr": "caminho.brr", "duration_s": 30, "pitch": 2048 (opcional: le o .brr.json)}]
Formato do registro (24 bytes, PLANO.md 3.1) e leitura de volta: read_tracks()."""
import json, os, struct, sys
sys.path.insert(0, os.path.dirname(__file__))
from fix_checksum import fix

BLK = 9

def cpu_addr(m, off):
    return m["cpuBase"] + off                       # HiROM 4 MB; ExHiROM entra na etapa 7

def title_bytes(t, size=32):
    b = "".join(c if 32 <= ord(c) < 127 else "?" for c in t).encode("ascii")[:size - 1]
    return b + b"\0" * (size - len(b))

def allocate(m, brrs):
    """brrs: lista de bytes. Retorna [(offset_arquivo, n_blocos)] e escreve via callback.  Nenhum bloco cruza o fim de um banco:
    blocos so comecam em lo <= 65527 e o leitor pula para o proximo banco quando lo >= 65528."""
    bank = m["bankSize"]
    cur, out = m["dataStart"], []
    for data in brrs:
        assert len(data) % BLK == 0
        lo = cur % bank
        if lo % BLK:
            lo += BLK - lo % BLK
        if lo > bank - BLK:
            cur += bank - cur % bank
        else:
            cur = cur - cur % bank + lo
        start, pos = cur, cur
        for i in range(len(data) // BLK):
            if pos % bank > bank - BLK:
                pos += bank - pos % bank
            pos += BLK
        out.append((start, len(data) // BLK, pos))
        cur = pos
    return out

def build(rom, m, tracks):
    assert len(tracks) <= m["maxTracks"]
    rom = bytearray(rom)
    data = [open(t["brr"], "rb").read() for t in tracks]
    plan = allocate(m, data)
    for i, (t, d, (start, n, end)) in enumerate(zip(tracks, data, plan)):
        assert end <= m["romSize"], "ROM cheia"
        pos = start
        for b in range(n):
            if pos % m["bankSize"] > m["bankSize"] - BLK:
                pos += m["bankSize"] - pos % m["bankSize"]
            rom[pos:pos + BLK] = d[b * BLK:(b + 1) * BLK]
            pos += BLK
        meta = json.load(open(t["brr"] + ".json")) if os.path.exists(t["brr"] + ".json") else {}
        pitch = t.get("pitch", meta.get("pitch", 0x1000))
        assert 0 <= t["duration_s"] <= 5999
        rec = (cpu_addr(m, start).to_bytes(3, "little") + n.to_bytes(3, "little") + struct.pack("<H", pitch)
               + (0).to_bytes(3, "little") + struct.pack("<H", 0)            # espectro (etapa 4.6)
               + (0xFFFFFF).to_bytes(3, "little") + struct.pack("<H", t.get("key_every", 0))
               + struct.pack("<HHBB", t["duration_s"], i, t.get("flags", 0), 0))
        assert len(rec) == m["recordSize"], len(rec)
        o = m["trackTable"] + i * m["recordSize"]
        rom[o:o + len(rec)] = rec
        o = m["titleTable"] + i * m["titleSize"]
        rom[o:o + m["titleSize"]] = title_bytes(t["title"], m["titleSize"])
    rom[m["infoBlock"] + 5] = len(tracks)
    fix(rom, m["headerOffset"])
    return bytes(rom)

def read_tracks(rom, m):
    assert rom[m["infoBlock"]:m["infoBlock"] + 4] == b"SAMP"
    out = []
    for i in range(rom[m["infoBlock"] + 5]):
        o = m["trackTable"] + i * m["recordSize"]
        r = rom[o:o + m["recordSize"]]
        addr, n = int.from_bytes(r[0:3], "little"), int.from_bytes(r[3:6], "little")
        pitch, = struct.unpack("<H", r[6:8])
        dur, tidx, flags = struct.unpack("<HHB", r[18:23])
        t = m["titleTable"] + tidx * m["titleSize"]
        title = rom[t:t + m["titleSize"]].split(b"\0")[0].decode("ascii")
        # le os blocos pelo mesmo caminho do 65816 (pula o fim do banco quando lo >= bankSize - 8)
        pos, blocks = addr - m["cpuBase"], bytearray()
        for _ in range(n):
            blocks += rom[pos:pos + BLK]
            pos += BLK
            if pos % m["bankSize"] >= m["bankSize"] - BLK + 1:
                pos += m["bankSize"] - pos % m["bankSize"]
        out.append(dict(addr=addr, n_blocks=n, pitch=pitch, duration_s=dur, title=title, flags=flags, brr=bytes(blocks)))
    return out

def screen_lines(tracks):
    """Texto esperado nas linhas da tela (colunas 0-31), como o 65816 desenha (ui.s)."""
    lines = {1: " SNESAMP - TRACK LIST"}
    if not tracks:
        lines[3] = " NO TRACKS IN THIS ROM"
    for i, t in enumerate(tracks[:20]):
        ttl = "".join(c if 32 <= ord(c) < 127 else "?" for c in t["title"])[:22]
        lines[3 + i] = f" {i + 1:02d} {ttl:<22} {t['duration_s'] // 60:02d}:{t['duration_s'] % 60:02d}"
    return lines

if __name__ == "__main__":
    tpl, man, trk, out = sys.argv[1:5]
    m = json.load(open(man))
    tracks = json.load(open(trk))
    base = os.path.dirname(os.path.abspath(trk))
    for t in tracks:
        t["brr"] = os.path.normpath(os.path.join(base, t["brr"]))
    rom = build(open(tpl, "rb").read(), m, tracks)
    open(out, "wb").write(rom)
    back = read_tracks(rom, m)
    for t, b in zip(tracks, back):
        assert open(t["brr"], "rb").read() == b["brr"], "BRR lido de volta difere: " + t["title"]
    print(f"{out}: {len(back)} faixas, dados conferidos na releitura")
    if "--expected" in sys.argv:
        e = sys.argv[sys.argv.index("--expected") + 1]
        L = screen_lines(back)
        open(e, "w").write("\n".join(f"{r}:{L[r]}" for r in sorted(L)) + "\n")
