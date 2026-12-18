; SNESAMP - inicializacao do PPU e carga da tela de texto (BG3, 2 bpp)
.p816
.smart +
.include "hw.inc"
.import textbuf, gfxbuf, oambuf
.importzp ui_dirty
.export init_ppu, load_text_screen, ui_flush

.segment "ZEROPAGE"
u_f: .res 1


.segment "RODATA"
zero:      .byte 0
font:      .incbin "font.bin"
font_end:
cgram:     .incbin "cgram.bin"
cgram_end:
skin_tiles: .incbin "skin_tiles.bin"
skin_tiles_end:
skin_map:  .incbin "skin_map.bin"
skin_map_end:
sprites:   .incbin "sprites.bin"
sprites_end:

.segment "CODE"
.a8
.i16
; Entrada: DBR = 0, tela em forced blank. Deixa o PPU limpo e em forced blank.
init_ppu:
    lda #$8F
    sta INIDISP
    ; $2101-$2133 = 0 (duas passadas: os registradores de rolagem sao escritos em duas vezes)
    ldy #2
@pass:
    ldx #$01
@regs:
    stz $2100,x
    inx
    cpx #$34
    bne @regs
    dey
    bne @pass
    ; VRAM inteira = 0 (DMA com origem fixa, 64 KB)
    lda #$80
    sta VMAIN
    ldx #0
    stx VMADDL
    lda #$09                    ; origem fixa, 2 registradores ($2118/$2119)
    sta DMAP0
    lda #$18
    sta BBAD0
    ldx #.loword(zero)
    stx A1T0L
    lda #^zero
    sta A1B0
    ldx #0                      ; 0 = 65536 bytes
    stx DAS0L
    lda #$01
    sta MDMAEN
    ; CGRAM inteira = 0
    stz CGADD
    lda #$08                    ; origem fixa, 1 registrador
    sta DMAP0
    lda #$22
    sta BBAD0
    ldx #.loword(zero)
    stx A1T0L
    ldx #$0200
    stx DAS0L
    lda #$01
    sta MDMAEN
    ; OAM: 128 sprites fora da tela (y = 240) + tabela alta zerada
    stz OAMADDL
    stz OAMADDH
    ldx #128
@oam:
    stz OAMDATA
    lda #$F0
    sta OAMDATA
    stz OAMDATA
    stz OAMDATA
    dex
    bne @oam
    ldx #32
@oamh:
    stz OAMDATA
    dex
    bne @oamh
    rts

; Carrega a interface: modo 1 com prioridade do BG3, BG1 (dinamico) $0000, BG2 (moldura) $0400, BG3 (texto) $0800,
; caracteres: BG3 $2000, BG1/BG2 $4000, sprites $6000 (palavras). Liga a tela no fim.
load_text_screen:
    lda #$09
    sta BGMODE                  ; modo 1, BG3 na frente
    stz BG1SC                   ; BG1: mapa em $0000, 32x32
    lda #$04
    sta BG2SC                   ; BG2: $0400
    lda #$08
    sta BG3SC                   ; BG3: $0800
    lda #$44
    sta BG12NBA                 ; caracteres do BG1 e do BG2 em $4000
    lda #$02
    sta BG34NBA                 ; caracteres do BG3 em $2000
    lda #$03
    sta OBSEL                   ; sprites 8x8 / 16x16, caracteres em $6000
    lda #$17
    sta TM                      ; BG1 + BG2 + BG3 + sprites
    lda #$80
    sta VMAIN
    ldx #$2000
    stx VMADDL
    ldx #.loword(font)
    ldy #(font_end - font)
    lda #^font
    jsr dma_vram
    ldx #$4000
    stx VMADDL
    ldx #.loword(skin_tiles)
    ldy #(skin_tiles_end - skin_tiles)
    lda #^skin_tiles
    jsr dma_vram
    ldx #$0400
    stx VMADDL
    ldx #.loword(skin_map)
    ldy #(skin_map_end - skin_map)
    lda #^skin_map
    jsr dma_vram
    ldx #$6000
    stx VMADDL
    ldx #.loword(sprites)
    ldy #(sprites_end - sprites)
    lda #^sprites
    jsr dma_vram
    stz CGADD
    stz DMAP0                   ; 1 registrador, origem incremental
    lda #$22
    sta BBAD0
    ldx #.loword(cgram)
    stx A1T0L
    lda #^cgram
    sta A1B0
    ldx #(cgram_end - cgram)
    stx DAS0L
    lda #$01
    sta MDMAEN
    ; texto, elementos dinamicos e sprites ja prontos no buffer
    stz ui_dirty
    lda #(1 | 2 | 4)
    sta ui_dirty
    jsr ui_flush
    lda #$0F
    sta INIDISP                 ; liga a tela, brilho maximo
    rts

; Envia os buffers que mudaram (bits de ui_dirty: 1 texto BG3, 2 elementos BG1 linhas 3 a 15, 4 OAM). Chamar logo depois do WAI.
ui_flush:
    lda ui_dirty
    beq @no
    sta u_f
    stz ui_dirty
    lda #$80
    sta VMAIN
    lda u_f
    and #1
    beq @g
    ldx #$0800
    stx VMADDL
    ldx #.loword(textbuf)
    ldy #(32 * 28 * 2)
    lda #$7E
    jsr dma_vram
@g: lda u_f
    and #2
    beq @o
    ldx #(3 * 32)
    stx VMADDL
    ldx #.loword(gfxbuf + 3 * 64)
    ldy #(13 * 64)
    lda #$7E
    jsr dma_vram
@o: lda u_f
    and #4
    beq @no
    stz OAMADDL
    stz OAMADDH
    stz DMAP0                   ; origem incremental, 1 registrador ($2104)
    lda #$04
    sta BBAD0
    ldx #.loword(oambuf)
    stx A1T0L
    lda #$7E
    sta A1B0
    ldx #544
    stx DAS0L
    lda #$01
    sta MDMAEN
@no:
    rts

; X = origem, Y = bytes, A = banco da origem; destino ja em VMADD
dma_vram:
    sta A1B0
    lda #$01
    sta DMAP0
    lda #$18
    sta BBAD0
    stx A1T0L
    sty DAS0L
    lda #$01
    sta MDMAEN
    rts
