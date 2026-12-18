; SNESAMP - ponto de entrada: reset, NMI e laco principal. O player esta em player.s, a tela em ui.s / ppu.s.
.p816
.smart +
.include "hw.inc"
.import init_ppu, load_text_screen, ui_flush
.import player_init, player_frame, mark, frames
.export reset, nmi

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
    lda #$80
    pha
    plb                         ; DBR = $80: registradores e WRAM baixa visiveis e $8000-FFFF = banco $C0 (rapido)
                                ; tanto no HiROM quanto no ExHiROM (no ExHiROM o banco $00:8000+ e o $40, nao o $C0)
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
