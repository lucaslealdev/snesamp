#!/usr/bin/env python3
"""Gera os graficos da ROM no diretorio de build (tema inspirado no Winamp 2 classico, arte propria). Uso: gen_gfx.py saida_dir

Camadas (modo 1, BG3 na frente):
  BG2 (4 bpp): moldura estatica: barra de titulo com frisos dourados, display preto (LCD), canaleta da busca, base dos botoes,
               canaleta do volume, barra de titulo da playlist, painel preto da playlist.
  BG1 (4 bpp): dinamicos: digitos grandes do tempo (7 segmentos), icone de estado, espectro, volume, botoes.
  BG3 (2 bpp): texto. Duas fontes de 192 caracteres (ASCII 0x20-0x7F e Latin-1 0xA0-0xFF):
               font.bin     = fina, renderizada da Pixel Operator Mono 8 (CC0, Jayvee Enaguas) - padrao
               font_alt.bin = grossa, font8x8 (dominio publico, D. Hepper / IBM VGA)
  Sprites: barra azul do cursor da playlist, marcador dourado da busca.

Saidas: font.bin, font_alt.bin, cgram.bin, skin_tiles.bin, skin_map.bin, sprites.bin, skin.inc, skin_bar.inc, skin_preview.png.
"""
import os, re, struct, sys, zlib

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
HERE = os.path.dirname(os.path.abspath(__file__))
GFX = os.path.join(HERE, "..", "rom", "gfx")

# ---------------------------------------------------------------- fontes (BG3, 2 bpp, 192 tiles)
CODES = list(range(0x20, 0x80)) + list(range(0xA0, 0x100))   # tile = c - 32 (c < 128) ou c - 64 (c >= 160)

def pack2(rows8):                                  # 8 bytes (bit 7 = pixel da esquerda) -> 16 bytes 2 bpp, cor 1
    return bytes(x for r in rows8 for x in (r, 0))

def font_classic():
    def table(name):
        src = open(os.path.join(GFX, name)).read()
        return [[int(v, 16) for v in m.group(1).split(",")] for m in re.finditer(r"\{\s*((?:0x[0-9a-fA-F]{2}\s*,?\s*){8})\}", src)]
    basic, ext = table("font8x8_basic.h"), table("font8x8_ext_latin.h")
    assert len(basic) == 128 and len(ext) == 96
    rev = lambda b: int(f"{b:08b}"[::-1], 2)       # a fonte tem o pixel da esquerda no bit 0
    glyph = lambda c: basic[c] if c < 128 else ext[c - 0xA0]
    return b"".join(pack2([rev(r) for r in glyph(c)]) for c in CODES)

def font_thin():
    from PIL import Image, ImageDraw, ImageFont
    f = ImageFont.truetype(os.path.join(GFX, "fonts", "PixelOperatorMono8.ttf"), 8)
    data = b""
    for c in CODES:
        im = Image.new("L", (8, 8), 0)
        if c != 0x7F and c != 0xA0:
            ImageDraw.Draw(im).text((0, 0), chr(c), font=f, fill=255)
        px = im.load()
        data += pack2([sum((1 << (7 - x)) for x in range(8) if px[x, y] >= 128) for y in range(8)])
    return data

thin, classic = font_thin(), font_classic()
assert len(thin) == len(classic) == 192 * 16
open(os.path.join(out, "font.bin"), "wb").write(thin)
open(os.path.join(out, "font_alt.bin"), "wb").write(classic)

# ---------------------------------------------------------------- cores da moldura (paleta 4 bpp 2; a 3 e o botao apertado)
(C_CLEAR, C_LCD, C_LIGHT, C_DARK, C_METAL, C_GOLD, C_ORANGE, C_GREEN, C_WHITE, C_TITLEBG, C_GROOVE, C_YELLOW, C_GRAY,
 C_BTNFACE, C_BTNICON, C_GOLDHI) = range(16)
SKIN = {C_CLEAR: "#000000", C_LCD: "#000000", C_LIGHT: "#8e8ea6", C_DARK: "#14141e", C_METAL: "#3b3b53", C_GOLD: "#b89a4c",
        C_ORANGE: "#ff9a00", C_GREEN: "#00e000", C_WHITE: "#ffffff", C_TITLEBG: "#25253a", C_GROOVE: "#0b0b12", C_YELLOW: "#ffe040",
        C_GRAY: "#6c6c84", C_BTNFACE: "#b9b9c6", C_BTNICON: "#101018", C_GOLDHI: "#e6cf82"}

def rgb(h):
    r, g, b = (int(h[i:i + 2], 16) >> 3 for i in (1, 3, 5))
    return r | (g << 5) | (b << 10)

W, H = 256, 224
img = [[C_METAL] * W for _ in range(H)]

def rect(x0, y0, x1, y1, c):
    for y in range(y0, y1):
        for x in range(x0, x1):
            img[y][x] = c

def bevel(x0, y0, x1, y1, tl, br):
    for x in range(x0, x1):
        img[y0][x] = tl; img[y1 - 1][x] = br
    for y in range(y0, y1):
        img[y][x0] = tl; img[y][x1 - 1] = br

def inset(x0, y0, x1, y1, fill):
    rect(x0, y0, x1, y1, fill); bevel(x0, y0, x1, y1, C_DARK, C_LIGHT)

def raised(x0, y0, x1, y1, fill):
    rect(x0, y0, x1, y1, fill); bevel(x0, y0, x1, y1, C_LIGHT, C_DARK)

def title_bar(y0, y1, gap_x0, gap_x1):
    """Barra de titulo estilo Winamp: fundo escuro com frisos dourados horizontais dos dois lados do texto."""
    rect(0, y0, W, y1, C_TITLEBG)
    for y in range(y0 + 2, y1 - 1, 2):
        for x0, x1 in ((6, gap_x0), (gap_x1, W - 6)):
            for x in range(x0, x1):
                img[y][x] = C_GOLD if (y - y0) % 4 == 2 else C_GOLDHI

raised(0, 0, W, H, C_METAL)
title_bar(0, 16, 92, 158)                          # titulo "SNESAMP" nas colunas 12-18 (a linha 0 cai no overscan)
bevel(0, 0, W, 16, C_LIGHT, C_DARK)
inset(8, 22, 248, 90, C_LCD)                      # display (linhas 3 a 10)
inset(8, 96, 248, 104, C_GROOVE)                  # busca (linha 12)
raised(6, 110, 90, 130, C_METAL)                  # base dos botoes (linhas 14 e 15)
inset(126, 113, 194, 119, C_GROOVE)               # volume (colunas 16 a 23, linha 14)
title_bar(132, 148, 92, 166)                      # barra de titulo da playlist: 16 px com o texto "PLAYLIST" na linha 17 (4 px de folga)
inset(8, 150, 248, 216, C_LCD)                    # playlist (linhas 19 a 26)

def blank(): return [[0] * 8 for _ in range(8)]

def pack4(t):
    b = bytearray()
    for pp in (0, 2):
        for y in range(8):
            for p in (pp, pp + 1):
                b.append(sum(((t[y][x] >> p) & 1) << (7 - x) for x in range(8)))
    return bytes(b)

tiles, index = [], {}
def add(t, dedupe=True):
    k = pack4(t)
    if dedupe and k in index: return index[k]
    index[k] = len(tiles); tiles.append(k)
    return index[k]

assert add(blank()) == 0
bg2 = []
for ty in range(28):
    for tx in range(32):
        bg2.append(add([[img[ty * 8 + y][tx * 8 + x] for x in range(8)] for y in range(8)]) | (2 << 10))
static_count = len(tiles)

const = {}
def named(name, t): const[name] = add(t, dedupe=False)
def from_rows(rows, pal): return [[pal.get(ch, 0) for ch in r] for r in rows]

# espectro: n linhas preenchidas de baixo para cima com a cor 1 (a paleta do tile escolhe a cor)
bar = [0]
for n in range(1, 9):
    t = blank()
    for y in range(8 - n, 8):
        for x in range(1, 7): t[y][x] = 1
    bar.append(add(t, dedupe=False))

# volume: faixa de 4 px no meio, cor 1 (a paleta escolhe verde/amarelo/vermelho); vazio = transparente (aparece a canaleta)
for name, w in (("T_VOL_HALF", 4), ("T_VOL_FULL", 8)):
    t = blank()
    for y in range(2, 5):
        for x in range(w): t[y][x] = 1
    named(name, t)

# icones de estado
named("T_ST_STOP", from_rows(["........", ".######.", ".######.", ".######.", ".######.", ".######.", ".######.", "........"], {"#": C_ORANGE}))
named("T_ST_PLAY", from_rows(["##......", "####....", "######..", "########", "######..", "####....", "##......", "........"], {"#": C_GREEN}))
named("T_ST_PAUSE", from_rows(["........", ".##..##.", ".##..##.", ".##..##.", ".##..##.", ".##..##.", ".##..##.", "........"], {"#": C_YELLOW}))

# digitos grandes do tempo: 7 segmentos verdes, 8x16 (2 tiles, de cima para baixo), traco de 2 px
SEG = {0: "abcdef", 1: "bc", 2: "abged", 3: "abgcd", 4: "fgbc", 5: "afgcd", 6: "afgedc", 7: "abc", 8: "abcdefg", 9: "abcfgd"}
def digit(d):
    g = [[0] * 8 for _ in range(16)]
    def h(y):                                      # segmento horizontal
        for yy in (y, y + 1):
            for x in range(2, 6): g[yy][x] = C_GREEN
    def v(x, y0):                                  # segmento vertical
        for yy in range(y0, y0 + 5):
            for xx in (x, x + 1): g[yy][xx] = C_GREEN
    s = SEG[d]
    if "a" in s: h(1)
    if "g" in s: h(7)
    if "d" in s: h(13)
    if "f" in s: v(0, 2)
    if "b" in s: v(6, 2)
    if "e" in s: v(0, 8)
    if "c" in s: v(6, 8)
    return g
for d in range(10):
    g = digit(d)
    a = add(g[:8], dedupe=False); b = add(g[8:], dedupe=False)
    assert b == a + 1
    const.setdefault("T_DIG0", a)
    assert a == const["T_DIG0"] + 2 * d
colon = [[0] * 8 for _ in range(16)]
for y in (4, 5, 10, 11):
    for x in (3, 4): colon[y][x] = C_GREEN
const["T_COLON"] = add(colon[:8], dedupe=False); add(colon[8:], dedupe=False)

# botoes de transporte 16x16 (2x2 tiles): face cinza clara com chanfro, icone escuro; apertado = paleta 3
def button(draw):
    b = [[C_BTNFACE] * 16 for _ in range(16)]
    for i in range(16):
        b[0][i] = b[i][0] = C_WHITE; b[15][i] = b[i][15] = C_DARK
        b[14][i] = C_GRAY if 0 < i < 15 else b[14][i]
        b[i][14] = C_GRAY if 0 < i < 15 else b[i][14]
    draw(b)
    return b
def tri(b, x0, y0, h, right=True):
    for dy in range(h):
        w = min(dy, h - 1 - dy) + 1
        for dx in range(w): b[y0 + dy][x0 + dx if right else x0 - dx] = C_BTNICON
def ic_prev(b):
    for y in range(4, 11): b[y][4] = C_BTNICON
    tri(b, 10, 4, 7, False)
def ic_play(b): tri(b, 5, 3, 9, True)
def ic_pause(b):
    for y in range(4, 11):
        for x in (5, 6, 9, 10): b[y][x] = C_BTNICON
def ic_stop(b):
    for y in range(4, 11):
        for x in range(4, 11): b[y][x] = C_BTNICON
def ic_next(b):
    for y in range(4, 11): b[y][10] = C_BTNICON
    tri(b, 4, 4, 7, True)
for name, fn in (("T_BTN_PREV", ic_prev), ("T_BTN_PLAY", ic_play), ("T_BTN_PAUSE", ic_pause), ("T_BTN_STOP", ic_stop), ("T_BTN_NEXT", ic_next)):
    b = button(fn)
    idx = [add([[b[ty * 8 + y][tx * 8 + x] for x in range(8)] for y in range(8)], dedupe=False) for ty in (0, 1) for tx in (0, 1)]
    assert idx == list(range(idx[0], idx[0] + 4))
    const[name] = idx[0]

assert len(tiles) <= 512, len(tiles)
open(os.path.join(out, "skin_tiles.bin"), "wb").write(b"".join(tiles))
open(os.path.join(out, "skin_map.bin"), "wb").write(b"".join(struct.pack("<H", t) for t in bg2) + bytes(2048 - 2 * len(bg2)))

# ---------------------------------------------------------------- sprites (paleta de sprites 0 = CGRAM 128-143)
S_BAR, S_THUMB, S_THUMBHI, S_THUMBLO = 1, 2, 3, 4
bar_spr = [[S_BAR] * 8 for _ in range(8)]
thumb = [[S_THUMB] * 8 for _ in range(8)]
for i in range(8):
    thumb[0][i] = S_THUMBHI; thumb[7][i] = S_THUMBLO; thumb[i][0] = S_THUMBHI
thumb_r = [[S_THUMB if x < 3 else 0 for x in range(8)] for _ in range(8)]
for x in range(4):
    thumb_r[0][x] = S_THUMBHI if x < 3 else 0; thumb_r[7][x] = S_THUMBLO if x < 3 else 0
for y in range(8): thumb_r[y][3] = 0; thumb_r[y][2] = S_THUMBLO
open(os.path.join(out, "sprites.bin"), "wb").write(pack4(bar_spr) + pack4(thumb) + pack4(thumb_r))

# ---------------------------------------------------------------- CGRAM
cg = [0] * 256
cg[0] = rgb("#000000")
text = {1: "#ffffff", 2: "#ff9a00", 3: "#7c7c94", 4: "#00e000", 5: "#00ff00", 6: "#d8d8e0"}   # BG3 (cor 1 de cada paleta 2 bpp)
for p, c in text.items():
    cg[p * 4 + 1] = rgb(c)
for i, c in SKIN.items():
    cg[32 + i] = rgb(c); cg[48 + i] = rgb(c)
cg[48 + C_BTNFACE] = rgb("#8a8a98")                # botao apertado: face mais escura e chanfro invertido
cg[48 + C_WHITE], cg[48 + C_DARK] = rgb(SKIN[C_DARK]), rgb(SKIN[C_WHITE])
for p, c in {4: "#18c818", 5: "#d8d820", 6: "#e89018", 7: "#e83018"}.items():   # espectro e volume: verde, amarelo, laranja, vermelho
    cg[p * 16 + 1] = rgb(c)
spr = {S_BAR: "#0a2a9a", S_THUMB: "#b89a4c", S_THUMBHI: "#ecd88c", S_THUMBLO: "#5c4c20"}
for i, c in spr.items():
    cg[128 + i] = rgb(c)
open(os.path.join(out, "cgram.bin"), "wb").write(b"".join(struct.pack("<H", v) for v in cg))

with open(os.path.join(out, "skin.inc"), "w") as f:
    f.write("; gerado por tools/gen_gfx.py - nao edite\n")
    for k, v in const.items():
        f.write(f"{k} = {v}\n")
    f.write(f"T_BAR1 = {bar[1]}\nSKIN_TILES = {len(tiles)}\nFONT_BYTES = {len(thin)}\n")
with open(os.path.join(out, "skin_bar.inc"), "w") as f:
    # bar_col[h]: 7 palavras do tilemap da coluna do espectro com altura h (0..56 px), linha 0 = topo
    attr = [0x1C, 0x18, 0x14, 0x10, 0x10, 0x10, 0x10]
    words = []
    for h in range(57):
        for r in range(7):
            fill = max(0, min(8, h - 8 * (6 - r)))
            words.append(0 if fill == 0 else bar[fill] | (attr[r] << 8))
    f.write("bar_col:\n" + "".join("    .word " + ", ".join(f"${w:04X}" for w in words[i:i + 7]) + "\n" for i in range(0, len(words), 7)))

# previa da moldura
def png(path, pix, w, h):
    raw = b"".join(b"\x00" + bytes(c for px in pix[y * w:(y + 1) * w] for c in px) for y in range(h))
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
rgbs = {i: tuple(int(c[k:k + 2], 16) for k in (1, 3, 5)) for i, c in SKIN.items()}
png(os.path.join(out, "skin_preview.png"), [rgbs[img[y][x]] for y in range(H) for x in range(W)], W, H)
print(f"{len(tiles)} tiles 4 bpp ({static_count} da moldura), fontes {len(thin)} B")
