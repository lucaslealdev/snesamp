; Cabecalho e vetores da variante HiROM 4 MB (bancos $C0-$FF; $00-$3F:8000-FFFF espelham $C0-$FF)
.import reset, nmi
.segment "HEADER"               ; arquivo $00FFC0
    .byte "SNESAMP"
    .res 14, $20
    .byte $31                   ; HiROM, FastROM (codigo e dados em $C0-$FF a 3,58 MHz)
    .byte $00                   ; so ROM
    .byte $0C                   ; 2^12 KB = 4 MB
    .byte $00                   ; sem SRAM
    .byte $01                   ; NTSC
    .byte $00, $00
    .word $FFFF, $0000          ; complemento, checksum (o gerador recalcula)
    .res 4, $FF
.segment "VECTORS"              ; $00FFE4 (= $C0FFE4)
    .word 0, 0, 0, .loword(nmi), 0, 0
    .word 0, 0
    .word 0, 0, 0, .loword(nmi), .loword(reset), 0
.segment "STREAM"
    .byte $FF                   ; forca o preenchimento ate o fim da ROM
