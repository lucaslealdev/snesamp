; SNESAMP - inicializacao do PPU e tela de teste (etapa 2)
.p816
.smart +
.include "hw.inc"
.export init_ppu, load_test_screen

.segment "RODATA"
zero:      .byte 0
tiles:     .incbin "tiles.bin"
tiles_end:
tilemap:   .incbin "tilemap.bin"
tilemap_end:
palette:   .incbin "palette.bin"
palette_end:

.segment "CODE"
; Entrada: A 8 bits, X/Y 16 bits, DBR = 0, tela em forced blank. Deixa o PPU limpo e em forced blank.
.a8
.i16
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

; Carrega a tela de teste: BG1 4 bpp, modo 1, tilemap em $0000, tiles em $1000 (palavras). Liga a tela no fim.
load_test_screen:
    lda #$01
    sta BGMODE
    stz BG1SC                   ; tilemap em $0000, 32x32
    lda #$01
    sta BG12NBA                 ; caracteres do BG1 em $1000
    lda #$01
    sta TM                      ; so BG1
    lda #$80
    sta VMAIN
    ; tilemap
    ldx #$0000
    stx VMADDL
    ldx #.loword(tilemap)
    ldy #(tilemap_end - tilemap)
    jsr dma_vram
    ; tiles
    ldx #$1000
    stx VMADDL
    ldx #.loword(tiles)
    ldy #(tiles_end - tiles)
    jsr dma_vram
    ; paleta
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

; X = origem (banco da ROM de dados), Y = bytes; destino ja em VMADD
dma_vram:
    lda #$01
    sta DMAP0
    lda #$18
    sta BBAD0
    stx A1T0L
    lda #^tiles
    sta A1B0
    sty DAS0L
    lda #$01
    sta MDMAEN
    rts
