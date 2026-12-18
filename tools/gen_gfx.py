#!/usr/bin/env python3
"""Gera os graficos da ROM (etapa 6) no diretorio de build. Uso: gen_gfx.py saida_dir

Camadas (modo 1): BG3 = texto 2 bpp (fonte 8x8 de dominio publico, rom/gfx/font8x8_basic.h), BG2 = moldura estatica 4 bpp
(desenhada num quadro de 256x224 pixels indexados e fatiada em tiles, sem repeticoes), BG1 = elementos dinamicos 4 bpp
(barras do espectro, botoes, barra de busca, volume, icone de estado), sprites = marcador da barra de busca.

Saidas: font.bin, cgram.bin (512 B), skin_tiles.bin (BG1/BG2, 4 bpp), skin_map.bin (mapa estatico do BG2, 32x32),
sprites.bin, skin.inc (constantes e tabelas para o ca65). Build reprodutivel: sem arquivos de entrada alem da fonte."""
import os, re, struct, sys

out = sys.argv[1]
os.makedirs(out, exist_ok=True)

# ---------------------------------------------------------------- fonte (BG3, 2 bpp)
src = open(os.path.join(os.path.dirname(__file__), "..", "rom", "gfx", "font8x8_basic.h")).read()
rows = [[int(v, 16) for v in m.group(1).split(",")] for m in re.finditer(r"\{\s*((?:0x[0-9a-fA-F]{2}\s*,?\s*){8})\}", src)]
assert len(rows) == 128, len(rows)
rev = lambda b: int(f"{b:08b}"[::-1], 2)        # a fonte tem o pixel da esquerda no bit 0; o SNES quer no bit 7
font = b"".join(bytes(x for r in rows[c] for x in (rev(r), 0)) for c in range(0x20, 0x80))
assert len(font) == 96 * 16
open(os.path.join(out, "font.bin"), "wb").write(font)

# ---------------------------------------------------------------- cores (indices das paletas 4 bpp do BG1/BG2)
C_CLEAR, C_PANEL, C_LIGHT, C_DARK, C_METAL, C_UNUSED5, C_ORANGE, C_GREEN, C_WHITE, C_RED, C_GROOVE, C_YELLOW, C_GRAY, C_ICON = range(14)

def rgb(h):
    r, g, b = (int(h[i:i + 2], 16) >> 3 for i in (1, 3, 5))
    return r | (g << 5) | (b << 10)

SKIN = {C_CLEAR: "#000000", C_PANEL: "#0d1018", C_LIGHT: "#b4bacb", C_DARK: "#232733", C_METAL: "#434a5a", C_UNUSED5: "#3a5f9a",
        C_ORANGE: "#ff9a00", C_GREEN: "#39e04f", C_WHITE: "#ffffff", C_RED: "#ff3b30", C_GROOVE: "#17301c", C_YELLOW: "#ffd23f",
        C_GRAY: "#8b93a7", C_ICON: "#e8eaf0"}

# ---------------------------------------------------------------- quadro estatico 256x224 (indices) -> BG2
W, H = 256, 224
img = [[C_METAL] * W for _ in range(H)]

def rect(x0, y0, x1, y1, c):                      # [x0, x1) x [y0, y1)
    for y in range(y0, y1):
        for x in range(x0, x1):
            img[y][x] = c

def bevel(x0, y0, x1, y1, tl, br):                # moldura de 1 px
    for x in range(x0, x1):
        img[y0][x] = tl; img[y1 - 1][x] = br
    for y in range(y0, y1):
        img[y][x0] = tl; img[y][x1 - 1] = br
    img[y0][x1 - 1] = br; img[y1 - 1][x0] = br

def inset(x0, y0, x1, y1, fill):
    rect(x0, y0, x1, y1, fill); bevel(x0, y0, x1, y1, C_DARK, C_LIGHT)

def raised(x0, y0, x1, y1, fill):
    rect(x0, y0, x1, y1, fill); bevel(x0, y0, x1, y1, C_LIGHT, C_DARK)

raised(0, 0, 256, 224, C_METAL)
# a barra de titulo (linhas 0 e 1) e feita a parte: gradiente de 14 tons na paleta 1, sem HDMA
inset(8, 22, 248, 90, C_PANEL)                    # painel do display (linhas 3 a 10, titulo na 10)
inset(8, 96, 248, 104, C_GROOVE)                  # canaleta da barra de busca (linha 12)
inset(8, 134, 248, 216, C_PANEL)                  # painel da playlist (linhas 17 a 26)
inset(126, 112, 194, 120, C_GROOVE)               # canaleta do volume (barra nas colunas 16 a 23, linha 14)
raised(6, 110, 90, 130, C_METAL)                  # base dos botoes (colunas 1 a 10, linhas 14 e 15)

# ---------------------------------------------------------------- tiles
def blank(): return [[0] * 8 for _ in range(8)]

def pack4(t):                                      # 8x8 de indices -> 32 bytes 4 bpp (planos 0-1 e 2-3)
    b = bytearray()
    for plane_pair in (0, 2):
        for y in range(8):
            for p in (plane_pair, plane_pair + 1):
                v = 0
                for x in range(8):
                    v |= ((t[y][x] >> p) & 1) << (7 - x)
                b.append(v)
    return bytes(b)

tiles, index = [], {}
def add(t, dedupe=True):
    k = pack4(t)
    if dedupe and k in index: return index[k]
    index[k] = len(tiles); tiles.append(k)
    return index[k]

TILE0 = add(blank())                               # tile 0 = transparente
assert TILE0 == 0
TOP, BOT = (0x5a, 0x86, 0xd0), (0x1c, 0x2e, 0x58)
def shade(k):                                      # k = 0..13 (topo a base)
    return tuple(TOP[i] + (BOT[i] - TOP[i]) * k // 13 for i in range(3))
def title_line_index(y):                           # linha 0 a 15 do quadro -> indice 2..15 da paleta 1 (a 1 e do texto verde do BG3)
    return 2 + min(13, max(0, y - 1))
bg2 = []
for ty in range(28):
    for tx in range(32):
        if ty < 2:
            t = [[title_line_index(ty * 8 + y)] * 8 for y in range(8)]
            bg2.append(add(t) | (1 << 10))             # paleta 1
            continue
        t = [[img[ty * 8 + y][tx * 8 + x] for x in range(8)] for y in range(8)]
        bg2.append(add(t) | (2 << 10))
static_count = len(tiles)

def tile_from(rows_, pal):                         # rows_ : 8 strings; pal: char -> indice
    return [[pal.get(ch, 0) for ch in r] for r in rows_]

const = {}
def named(name, t):
    const[name] = add(t, dedupe=False)

# barras do espectro: n linhas de baixo para cima (cor 1; a paleta do tile da a cor); n = 0 e o tile transparente
bar = [TILE0]
for n in range(1, 9):
    t = blank()
    for y in range(8 - n, 8):
        for x in range(1, 7):
            t[y][x] = 1
    bar.append(add(t, dedupe=False))

# barra de busca: preenchimento da parte ja tocada (faixa de 4 px no meio da canaleta) e volume (vazio / meio / cheio)
t = blank()
for y in range(2, 6):
    for x in range(8): t[y][x] = C_GREEN
named("T_SEEKFILL", t)
for name, w in (("T_VOL_EMPTY", 0), ("T_VOL_HALF", 4), ("T_VOL_FULL", 8)):
    t = blank()
    for y in range(2, 6):
        for x in range(8): t[y][x] = C_GREEN if x < w else C_GROOVE
    named(name, t)

# icones de estado 8x8 (BG1)
named("T_ST_STOP", tile_from(["........", ".######.", ".######.", ".######.", ".######.", ".######.", ".######.", "........"], {"#": C_ORANGE}))
named("T_ST_PLAY", tile_from(["..#.....", "..###...", "..#####.", "..######", "..#####.", "..###...", "..#.....", "........"], {"#": C_GREEN}))
named("T_ST_PAUSE", tile_from(["........", ".##..##.", ".##..##.", ".##..##.", ".##..##.", ".##..##.", ".##..##.", "........"], {"#": C_YELLOW}))

# botoes de transporte 16x16 = 2x2 tiles, face metalica com chanfro; pressionado = mesma imagem com a paleta 3 (claro/escuro trocados)
def button(draw_icon):
    b = [[C_METAL] * 16 for _ in range(16)]
    for i in range(16):
        b[0][i] = b[i][0] = C_LIGHT; b[15][i] = b[i][15] = C_DARK
    draw_icon(b)
    return b

def tri(b, x0, y0, h, right=True):                # triangulo de altura h, apontando para a direita ou esquerda
    for dy in range(h):
        w = min(dy, h - 1 - dy) + 1
        for dx in range(w):
            x = x0 + dx if right else x0 - dx
            b[y0 + dy][x] = C_ICON

def ic_play(b): tri(b, 5, 3, 10, True); [tri(b, 5, 3, 10, True)]
def ic_prev(b):
    for y in range(4, 12): b[y][4] = b[y][5] = C_ICON
    tri(b, 11, 4, 8, False)
def ic_next(b):
    for y in range(4, 12): b[y][10] = b[y][11] = C_ICON
    tri(b, 4, 4, 8, True)
def ic_pause(b):
    for y in range(4, 12):
        for x in (5, 6, 9, 10): b[y][x] = C_ICON
def ic_stop(b):
    for y in range(5, 11):
        for x in range(5, 11): b[y][x] = C_ICON

for name, fn in (("T_BTN_PREV", ic_prev), ("T_BTN_PLAY", ic_play), ("T_BTN_PAUSE", ic_pause), ("T_BTN_STOP", ic_stop), ("T_BTN_NEXT", ic_next)):
    b = button(fn)
    idx = [add([[b[ty * 8 + y][tx * 8 + x] for x in range(8)] for y in range(8)], dedupe=False) for ty in (0, 1) for tx in (0, 1)]
    assert idx == list(range(idx[0], idx[0] + 4))
    const[name] = idx[0]

assert len(tiles) <= 512, len(tiles)
open(os.path.join(out, "skin_tiles.bin"), "wb").write(b"".join(tiles))
open(os.path.join(out, "skin_map.bin"), "wb").write(b"".join(struct.pack("<H", t) for t in bg2) + bytes(2048 - 2 * len(bg2)))

# ---------------------------------------------------------------- sprites: marcador da barra de busca (8x8, 4 bpp, cores 1 e 2)
knob = [[0] * 8 for _ in range(8)]
for y in range(8):
    for x in range(2, 6):
        knob[y][x] = 1
for y in range(8):
    knob[y][2] = 2
knob[0][3] = knob[0][4] = 2
open(os.path.join(out, "sprites.bin"), "wb").write(pack4(knob))

# ---------------------------------------------------------------- CGRAM completa (256 entradas)
cg = [0] * 256
cg[0] = rgb("#0b0d12")
text = {1: "#e8eaf0", 2: "#ff9a00", 3: "#8b93a7", 4: "#4cd964"}   # paletas 2 bpp do BG3 (cor 1 de cada); 5 e 6 ficam livres (CGRAM 21 e 25 sao do gradiente)
for p, c in text.items():
    cg[p * 4 + 1] = rgb(c)
for i, c in SKIN.items():
    cg[32 + i] = rgb(c)                            # paleta 4 bpp 2: moldura e icones
    cg[48 + i] = rgb(c)                            # paleta 3: igual, com claro e escuro trocados (botao apertado)
cg[48 + C_LIGHT], cg[48 + C_DARK] = cg[32 + C_DARK], cg[32 + C_LIGHT]
bars = {4: "#39e04f", 5: "#ffd23f", 6: "#ff9a00", 7: "#ff3b30"}   # paletas 4 a 7: verde, amarelo, laranja, vermelho (cor 1)
for p, c in bars.items():
    cg[p * 16 + 1] = rgb(c)
for k in range(14):
    cg[16 + 2 + k] = rgb('#%02x%02x%02x' % shade(k))     # paleta 1 do BG2: gradiente da barra de titulo
cg[128 + 1] = rgb("#ffffff"); cg[128 + 2] = rgb("#8b93a7")
open(os.path.join(out, "cgram.bin"), "wb").write(b"".join(struct.pack("<H", v) for v in cg))

with open(os.path.join(out, "skin.inc"), "w") as f:          # so constantes (podem ser incluidas em qualquer lugar)
    f.write("; gerado por tools/gen_gfx.py - nao edite\n")
    for k, v in const.items():
        f.write(f"{k} = {v}\n")
    f.write(f"T_BAR1 = {bar[1]}\nSKIN_TILES = {len(tiles)}\n")
with open(os.path.join(out, "skin_bar.inc"), "w") as f:      # dados: incluir no RODATA
    # bar_col: para cada altura h (0..56 px) as 7 palavras do tilemap da coluna (linha 0 = topo): tile | atributo << 8
    # cor por linha (de cima para baixo): vermelho, laranja, amarelo, verde x4 (paletas 7, 6, 5, 4); prioridade 0
    attr = [0x1C, 0x18, 0x14, 0x10, 0x10, 0x10, 0x10]
    words = []
    for h in range(57):
        for r in range(7):
            fill = max(0, min(8, h - 8 * (6 - r)))
            words.append(0 if fill == 0 else bar[fill] | (attr[r] << 8))
    f.write("bar_col:\n" + "".join("    .word " + ", ".join(f"${w:04X}" for w in words[i:i + 7]) + "\n" for i in range(0, len(words), 7)))
# previa da moldura (PNG) para conferir o desenho sem rodar a ROM
import zlib
def png(path, pix, w, h):
    raw = b"".join(b"\x00" + bytes(c for px in pix[y * w:(y + 1) * w] for c in px) for y in range(h))
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
rgbs = {i: tuple(int(c[k:k + 2], 16) for k in (1, 3, 5)) for i, c in SKIN.items()}
rgbs[C_CLEAR] = (11, 13, 18)
png(os.path.join(out, "skin_preview.png"), [rgbs[img[y][x]] for y in range(H) for x in range(W)], W, H)
print(f"{len(tiles)} tiles 4 bpp ({static_count} da moldura estatica)")
