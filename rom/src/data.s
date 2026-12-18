; SNESAMP - tabelas do template (etapa 3). O gerador (site / tools/inject_table.py) escreve aqui.
; Formato: PLANO.md secao 3. Enderecos fixos pelo linker (cfg), lidos de build/manifest.json.
.export track_info, track_table, title_table

.segment "INFO"                 ; 16 bytes logo antes da tabela de faixas
track_info:
    .byte "SAMP"                ; +0 magica
    .byte 1                     ; +4 versao do formato
    .byte 0                     ; +5 quantidade de faixas (0 = ROM sem musica gravada)
    .byte 0                     ; +6 flags
    .byte 0                     ; +7 reservado
    .res 8, 0                   ; +8 reservado

.segment "TRACKS"
track_table:    .res 99 * 24, $FF

.segment "TITLES"
title_table:    .res 99 * 32, $00
