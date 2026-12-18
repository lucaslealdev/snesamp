; SNESAMP - ponto de entrada: reset, NMI e laco principal. O player esta em player.s, a tela em ui.s / ppu.s.
.p816
.smart +
.include "hw.inc"
.import init_ppu, load_text_screen, ui_flush
.import player_init, player_frame, mark, frames

.segment "CODE"
reset:
    sei
    clc
    xce
    jml @bank
@bank:
    rep #$30
    ldx #$1FFF
    txs
    lda #0
    tcd
    ldx #0
@clr:
    stz $0000,x
    inx
    inx
    cpx #$1E00
    bne @clr
    sep #$20
    lda #$00
    pha
    plb                         ; DBR = 0 (registradores); dados da ROM por enderecamento longo
    stz NMITIMEN
    lda #$01
    sta MEMSEL                  ; FastROM
    jsr init_ppu
    jsr player_init             ; cabecalho do SNES -> driver -> tela; nao toca ate o usuario apertar A/B
    jsr load_text_screen
    lda #$5A
    sta mark
    lda #$81
    sta NMITIMEN                ; NMI + leitura automatica do joypad
main:
    wai
    jsr ui_flush                ; DMA do texto no inicio do vblank
    jsr player_frame
    bra main

nmi:
    rep #$20
    pha
    sep #$20
    lda RDNMI
    rep #$20
    inc frames
    pla
    rti

.segment "HEADER"
    .byte "SNESAMP"
    .res 14, $20
    .byte $31                   ; HiROM, FastROM (codigo e dados em $C0-$FF a 3,58 MHz)
    .byte $00
    .byte $0C                   ; 4 MB
    .byte $00
    .byte $01                   ; NTSC
    .byte $00, $00
    .word $FFFF, $0000
    .res 4, $FF

.segment "VECTORS"
    .word 0, 0, 0, .loword(nmi), 0, 0
    .word 0, 0
    .word 0, 0, 0, .loword(nmi), .loword(reset), 0

.segment "STREAM"
    .byte $FF                   ; forca o preenchimento de $C10000 ate o fim da ROM (4 MB)
