; Cabecalho e vetores da variante para o sd2snes (64 KB)
.import reset, nmi
.segment "HEADER"               ; arquivo $00FFB0
    .byte "00", "SAMP"
    .res 10, 0
    .byte "SNESAMP"
    .res 14, $20
    .byte $31                   ; HiROM, FastROM
    .byte $00                   ; so ROM
    .byte $06                   ; 2^6 KB = 64 KB
    .byte $00                   ; sem SRAM
    .byte $01                   ; NTSC
    .byte $33, $00
    .word $FFFF, $0000          ; complemento, checksum
    .res 4, $FF
.segment "VECTORS"              ; $00FFE4 (= $C0FFE4)
    .word 0, 0, 0, .loword(nmi), 0, 0
    .word 0, 0
    .word 0, 0, 0, .loword(nmi), .loword(reset), 0
