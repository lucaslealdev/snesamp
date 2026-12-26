; SNESAMP no sd2snes - tabelas que o firmware do cartucho escreve antes de ligar o SNES (e LIVE, 30x por segundo).
; Os enderecos sao fixos (cfg/msu64.cfg) e tem de ser os mesmos de src/snesamp.h do sd2snes.
.export track_info, title_table, time_table, live, live_rate

.segment "TITLES"
title_table:    .res 99 * 64, 0 ; Latin-1, terminados em zero

.segment "TIMES"
time_table:     .res 99 * 2, 0  ; duracao em segundos; 0 = desconhecida

.segment "LIVE"
live:                           ; +0 seq (muda por ultimo), +1 segundos, +3 barra (0 a 225), +4 espectro (16 x 4 bits)
    .res 20, 0
live_rate:                      ; bloco de diagnostico + 4: taxa em Hz
    .res 2, 0

.segment "INFO"
track_info:
    .byte "SAMP"                ; +0 magica
    .byte 2                     ; +4 versao: controle pelos registradores do MSU-1
    .byte 0                     ; +5 quantidade de faixas
    .byte 0, 0                  ; +6 reservado
    .byte 0                     ; +8 faixa inicial
    .word 0                     ; +9 musicas da pasta que nao couberam na lista
    .res 5, 0
