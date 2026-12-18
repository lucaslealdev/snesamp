; Cabecalho e vetores da variante ExHiROM 8 MB.
; Mapa: arquivo $000000-$3FFFFF = bancos $C0-$FF (rapidos); arquivo $400000-$7DFFFF = bancos $40-$7D (lentos).
; O banco $00:8000-FFFF espelha $40:8000-FFFF: o cabecalho (arquivo $40FFC0) e os vetores ficam no banco $40, junto com
; dois trampolins; todo o resto (codigo, tabelas) continua no banco $C0, como na variante de 4 MB.
.p816
.import reset, nmi
.segment "STUB"                 ; $40FF80 = $00:FF80
stub_reset:
    sei
    clc
    xce
    jml reset
stub_nmi:
    jml nmi
.segment "HEADER40"             ; arquivo $40FFC0
    .byte "SNESAMP"
    .res 14, $20
    .byte $35                   ; ExHiROM, FastROM
    .byte $00
    .byte $0D                   ; 2^13 KB = 8 MB
    .byte $00
    .byte $01
    .byte $00, $00
    .word $FFFF, $0000
    .res 4, $FF
.segment "VECTORS40"            ; $40FFE4 = $00:FFE4
    .word 0, 0, 0, .loword(stub_nmi), 0, 0
    .word 0, 0
    .word 0, 0, 0, .loword(stub_nmi), .loword(stub_reset), 0
.segment "STREAM"
    .byte $FF
.segment "STREAM2"
    .byte $FF
