#!/usr/bin/env python3
"""Referencia em Python do alocador da ROM (o JS da etapa 4.8 deve gerar bytes identicos).
Uso: inject_table.py template.sfc manifest.json faixas.json saida.sfc [--expected tela.txt]
faixas.json: [{"title": "...", "brr": "caminho.brr", "duration_s": 30, "pitch": 2048 (opcional: le o .brr.json),
"spectrum": "caminho.bin" (opcional, 8 B por quadro), "key_every": 0, "flags": 0}]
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

def allocate(m, tracks):
    """tracks: lista de (brr_bytes, espectro_bytes). Retorna [(brr_off, n_blocos, spec_off, spec_frames, fim)].
    BRR: nenhum bloco cruza o fim de um banco (blocos so comecam em lo <= bankSize-9; o leitor pula quando lo >= bankSize-8);
    cada faixa comeca em multiplo de 9 dentro do banco. Espectro: 8 bytes por quadro, alinhado a 8 (65536 e multiplo de 8,
    entao nenhum quadro cruza banco), logo depois do BRR da faixa."""
    bank = m["bankSize"]
    cur, out = m["dataStart"], []
    for brr, spec in tracks:
        assert len(brr) % BLK == 0 and len(spec) % 8 == 0
        lo = cur % bank
        if lo % BLK:
            lo += BLK - lo % BLK
        if lo > bank - BLK:
            cur += bank - cur % bank
        else:
            cur = cur - cur % bank + lo
        start, pos = cur, cur
        for i in range(len(brr) // BLK):
            if pos % bank > bank - BLK:
                pos += bank - pos % bank
            pos += BLK
        sstart = 0
        if spec:
            sstart = (pos + 7) // 8 * 8
            pos = sstart + len(spec)
        out.append((start, len(brr) // BLK, sstart, len(spec) // 8, pos))
        cur = pos
    return out

def build(rom, m, tracks):
    assert len(tracks) <= m["maxTracks"]
    rom = bytearray(rom)
    data = [(open(t["brr"], "rb").read(), open(t["spectrum"], "rb").read() if t.get("spectrum") else b"") for t in tracks]
    plan = allocate(m, data)
    for i, (t, (d, sp), (start, n, sstart, sframes, end)) in enumerate(zip(tracks, data, plan)):
        assert end <= m["romSize"], "ROM cheia"
        pos = start
        for b in range(n):
            if pos % m["bankSize"] > m["bankSize"] - BLK:
                pos += m["bankSize"] - pos % m["bankSize"]
            rom[pos:pos + BLK] = d[b * BLK:(b + 1) * BLK]
            pos += BLK
        if sp:
            rom[sstart:sstart + len(sp)] = sp
        meta = json.load(open(t["brr"] + ".json")) if os.path.exists(t["brr"] + ".json") else {}
        pitch = t.get("pitch", meta.get("pitch", 0x1000))
        assert 0 <= t["duration_s"] <= 5999
        rec = (cpu_addr(m, start).to_bytes(3, "little") + n.to_bytes(3, "little") + struct.pack("<H", pitch)
               + (cpu_addr(m, sstart) if sstart else 0).to_bytes(3, "little") + struct.pack("<H", sframes)
               + (0xFFFFFF).to_bytes(3, "little") + struct.pack("<H", t.get("key_every", 0))
               + struct.pack("<HHBB", t["duration_s"], i, t.get("flags", 0), 0))
        assert len(rec) == m["recordSize"], len(rec)
        o = m["trackTable"] + i * m["recordSize"]
        rom[o:o + len(rec)] = rec
        o = m["titleTable"] + i * m["titleSize"]
        rom[o:o + m["titleSize"]] = title_bytes(t["title"], m["titleSize"])
    rom[m["infoBlock"] + 5] = len(tracks)
    rom[m["infoBlock"] + 8:m["infoBlock"] + 10] = struct.pack("<H", 0xACE1)      # semente do embaralhamento (rom.js DEFAULT_SEED)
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
        saddr, sframes = int.from_bytes(r[8:11], "little"), struct.unpack("<H", r[11:13])[0]
        keyev, = struct.unpack("<H", r[16:18])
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
        spec = rom[saddr - m["cpuBase"]:saddr - m["cpuBase"] + 8 * sframes] if saddr else b""
        out.append(dict(addr=addr, n_blocks=n, pitch=pitch, duration_s=dur, title=title, flags=flags, brr=bytes(blocks),
                        spec_addr=saddr, spec_frames=sframes, spectrum=bytes(spec), key_every=keyev))
    return out

def screen_lines(tracks):
    """Texto do BG3 logo depois de ligar (parado, cursor na faixa 0, volume 12, modo OFF), como o 65816 desenha (ui.s)."""
    clean = lambda t: "".join(c if 32 <= ord(c) < 127 else "?" for c in t)
    mmss = lambda s: f"{s // 60:02d}:{s % 60:02d}"
    L = {0: " SNESAMP", 14: (" " * 12 + "VOL").ljust(25) + "12"}
    if not tracks:
        L[5] = "   NO TRACKS IN THIS ROM"
        return L
    t0 = tracks[0]
    L[4] = "   00:00"
    L[5] = "   / " + mmss(t0["duration_s"])
    L[6] = f"   {t0['pitch'] // 128} kHz"
    L[7] = f"   TRK 01/{len(tracks):02d}"
    L[8] = "   MODE:OFF"
    L[10] = "  " + clean(t0["title"])[:28]
    for i, t in enumerate(tracks[:10]):
        L[17 + i] = f"  {'>' if i == 0 else ' '} {i + 1:02d} {clean(t['title'])[:17]:<17} {mmss(t['duration_s'])}"
    return L

if __name__ == "__main__":
    tpl, man, trk, out = sys.argv[1:5]
    m = json.load(open(man))
    tracks = json.load(open(trk))
    base = os.path.dirname(os.path.abspath(trk))
    for t in tracks:
        for k in ("brr", "spectrum"):
            if t.get(k):
                t[k] = os.path.normpath(os.path.join(base, t[k]))
    rom = build(open(tpl, "rb").read(), m, tracks)
    open(out, "wb").write(rom)
    back = read_tracks(rom, m)
    for t, b in zip(tracks, back):
        assert open(t["brr"], "rb").read() == b["brr"], "BRR lido de volta difere: " + t["title"]
        if t.get("spectrum"):
            assert open(t["spectrum"], "rb").read() == b["spectrum"], "espectro lido de volta difere: " + t["title"]
    print(f"{out}: {len(back)} faixas, dados conferidos na releitura")
    if "--expected" in sys.argv:
        e = sys.argv[sys.argv.index("--expected") + 1]
        L = screen_lines(back)
        open(e, "w").write("\n".join(f"{r}:{L[r]}" for r in sorted(L)) + "\n")
