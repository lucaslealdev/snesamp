; SNESAMP - inicializacao do PPU e carga da tela de texto (BG3, 2 bpp)
.p816
.smart +
.include "hw.inc"
.import textbuf
.importzp ui_dirty
.export init_ppu, load_text_screen, ui_flush

.segment "RODATA"
zero:      .byte 0
font:      .incbin "font.bin"
font_end:
palette:   .incbin "palette.bin"
palette_end:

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

; Tela de texto: modo 1, so o BG3 (2 bpp). Tilemap em $0800, fonte em $2000 (palavras). Liga a tela no fim.
load_text_screen:
    lda #$01
    sta BGMODE
    lda #$08
    sta BG3SC                   ; tilemap do BG3 em $0800, 32x32
    lda #$02
    sta BG34NBA                 ; caracteres do BG3 em $2000
    lda #$04
    sta TM                      ; so BG3
    lda #$80
    sta VMAIN
    ldx #$0800
    stx VMADDL
    ldx #.loword(textbuf)       ; WRAM $7E:0000 + endereco baixo
    ldy #(32 * 28 * 2)
    lda #$7E
    jsr dma_vram
    ldx #$2000
    stx VMADDL
    ldx #.loword(font)
    ldy #(font_end - font)
    lda #^font
    jsr dma_vram
    stz CGADD
    stz DMAP0                   ; 1 registrador, origem incremental
    lda #$22
    sta BBAD0
    ldx #.loword(palette)
    stx A1T0L
    lda #^palette
    sta A1B0
    ldx #(palette_end - palette)
    stx DAS0L
    lda #$01
    sta MDMAEN
    lda #$0F
    sta INIDISP                 ; liga a tela, brilho maximo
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

; Envia o buffer de texto ao VRAM se mudou (chamar no inicio do vblank, logo depois do WAI).
ui_flush:
    lda ui_dirty
    beq @no
    stz ui_dirty
    lda #$80
    sta VMAIN
    ldx #$0800
    stx VMADDL
    ldx #.loword(textbuf)
    ldy #(32 * 28 * 2)
    lda #$7E
    jmp dma_vram
@no:
    rts
