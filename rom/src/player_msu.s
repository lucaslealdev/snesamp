; SNESAMP no sd2snes - player: o cartucho decodifica e toca; aqui so ficam a playlist, os controles e o relogio.
; Fala com o firmware (src/snesamp.c do sd2snes) pelos registradores do MSU-1:
;   segundo inicial em $2000-$2003, faixa em $2004-$2005, espera "ocupado" cair, volume em $2006, tocar/pausar em $2007.
; O firmware repete a faixa sozinho (bit de repeticao) e apaga o bit "tocando" quando ela acaba.
.p816
.smart +
.include "hw.inc"
.import track_info, time_table, live, live_rate
.import ui_init, ui_update
.export player_init, player_frame
.exportzp state, cur_idx, cursor, vol, mode, elapsed, ntracks, btn_i, btn_t, sp_i, bar, khz, no_core
.export spec_bars, mark, frames, order

MSU_STATUS  = $2000             ; leitura. 6: ocupado, 4: tocando, 3: erro
MSU_ID      = $2002
MSU_SEEK    = $2000             ; escrita
MSU_TRACK   = $2004
MSU_VOLUME  = $2006
MSU_CONTROL = $2007

VOL_DEFAULT = 12
SEEK_SECS   = 10
START_WAIT  = 120               ; quadros que o firmware tem para comecar a tocar

.include "defs.inc"

.segment "ZEROPAGE"
state:     .res 1
cur_idx:   .res 1               ; faixa que toca agora
cur_opos:  .res 1               ; posicao dela em order[]
cursor:    .res 1
vol:       .res 1
mode:      .res 1               ; 0 off, 1 uma, 2 todas, 3 aleatorio, 4 aleatorio + todas
repeat:    .res 1
shuffle:   .res 1
ord_n:     .res 2               ; (16 bits: find_opos compara com X)
ntracks:   .res 1
seed:      .res 2
elapsed:   .res 2               ; segundos decorridos
bar:       .res 1               ; posicao na faixa, 0 a 225
khz:       .res 1               ; taxa da faixa; 0 = ainda nao se sabe
no_core:   .res 1               ; 1 = a ROM foi aberta sem o core do player
opening:   .res 1               ; faixa pedida, o firmware ainda esta abrindo
seen:      .res 1               ; a faixa ja apareceu tocando
wait:      .res 1               ; quadros ate desistir de ver a faixa tocando
errn:      .res 1               ; faixas seguidas que nao tocaram
seq:       .res 1               ; ultimo bloco vivo lido
start:     .res 2               ; segundo inicial pedido
t0:        .res 2
mulA:      .res 4
mulB:      .res 2
mulR:      .res 4
joy:       .res 2
joy_old:   .res 2
joy_new:   .res 2
sh_i:      .res 1
sh_j:      .res 1
sh_m:      .res 1
sh_mask:   .res 1
bo_i:      .res 1
sp_i:      .res 2               ; muda quando chega um espectro novo
btn_i:     .res 1               ; botao desenhado como apertado (0 prev, 1 play, 2 pause, 3 stop, 4 next)
btn_t:     .res 1               ; quadros restantes do realce

.segment "BSS"
mark:      .res 1               ; $5A = chegou ao laco principal
frames:    .res 2
spec_bars: .res 8               ; 16 barras de 4 bits
order:     .res 100             ; ordem de reproducao (indices de faixa)

.segment "RODATA"
.include "modes.inc"
dsp_regs:                       ; registrador, valor
    .byte $5C, $FF              ; solta todas as vozes
    .byte $0C, 0, $1C, 0        ; volume geral (so o do DSP: o som do cartucho entra depois dele)
    .byte $2C, 0, $3C, 0        ; volume do eco
    .byte $6C, $20              ; sai do mudo, eco sem escrita na memoria
dsp_regs_end:

.segment "CODE"
.a8
.i16

; ================================================================ inicializacao
player_init:
    jsr unmute
    lda #VOL_DEFAULT
    sta vol
    ldx MSU_ID
    cpx #('S' | ('-' << 8))
    beq @core
    inc no_core                 ; ntracks fica em 0: a tela mostra o aviso e nada mais responde
    jmp ui_init
@core:
    lda f:track_info+5
    cmp #100
    bcc @n
    lda #99
@n: sta ntracks
    jsr build_order
    lda ntracks
    beq @ui
    lda f:track_info+8
    cmp ntracks
    bcc @first
    lda #0
@first:
    sta cursor
    jsr play_from_start         ; toca sozinho
@ui:
    jmp ui_init

; O DSP liga mudo, e isso cala tambem o som do cartucho. O programa de carga do SPC700 consegue escrever nele sozinho:
; blocos de dois bytes a partir de $F2 (registrador) e $F3 (valor).
unmute:
    ldx #$BBAA
@w: cpx APU0
    bne @w
    lda #$CC
    ldy #0
@next:
    ldx #$00F2
    stx APU2
    pha
    lda #1
    sta APU1
    pla
    sta APU0
@w2: cmp APU0
    bne @w2
    ldx #0
@byte:
    phx
    tyx
    lda f:dsp_regs,x
    plx
    iny
    sta APU1
    txa
    sta APU0
@w3: cmp APU0
    bne @w3
    inx
    cpx #2
    bne @byte
    lda #3                      ; o proximo bloco comeca com o ultimo contador + 2 (e nunca 0)
    cpy #(dsp_regs_end - dsp_regs)
    bne @next
    rts

; ================================================================ aritmetica
.include "mul16.inc"

.include "order.inc"

; ================================================================ comandos para o firmware
; pede a faixa cur_idx a partir do segundo start; nao mexe em state
request:
    lda cur_idx
    jsr find_opos
    sta cur_opos
    ldx start
    stx elapsed
    stx MSU_SEEK
    ldx #0
    stx MSU_SEEK+2
    lda cur_idx
    sta MSU_TRACK
    stz MSU_TRACK+1             ; o byte alto dispara
    lda #1
    sta opening
    stz seen
    rts

; toca ou retoma a faixa ja aberta
start_play:
    stz seen
    lda #START_WAIT
    sta wait
    jsr apply_vol
    bra send_play

; o modo mudou: a faixa que toca passa a repetir, ou deixa de repetir
mode_changed:
    lda state
    cmp #ST_PLAY
    bne @no
    lda opening
    beq send_play
@no:
    rts

send_play:
    lda repeat
    cmp #1
    beq @one
    lda #1
    bra @s
@one:
    lda #3
@s: sta MSU_CONTROL
    rts

apply_vol:                      ; 0 a 15 -> 0 a 255
    lda vol
    asl
    asl
    asl
    asl
    ora vol
    sta MSU_VOLUME
    rts

; faixa em A, a partir do inicio
play_from_start:
    sta cur_idx
    ldx #0
    stx start
    stz bar
    stz khz
    jsr clear_spec
    lda #ST_PLAY
    sta state
    jmp request

do_pause:
    stz MSU_CONTROL
    lda #ST_PAUSE
    sta state
    rts

do_resume:
    lda #ST_PLAY
    sta state
    lda opening                 ; ainda abrindo: service comeca a tocar quando puder
    beq start_play
    rts

do_stop:
    stz MSU_CONTROL
    lda #ST_STOP
    sta state
    ldx #0
    stx elapsed
    stz bar
    stz errn
    rts

; +-SEEK_SECS na faixa atual (A = 0: para tras, 1: para frente). Pausado, continua pausado.
do_seek:
    cmp #0
    rep #$20
    bne @fwd
    lda elapsed
    sec
    sbc #SEEK_SECS
    bcs @ok
    lda #0
    bra @ok
@fwd:
    lda cur_idx
    and #$00FF
    asl
    tax
    lda elapsed
    clc
    adc #SEEK_SECS
    sta start
    lda f:time_table,x
    beq @go                     ; duracao desconhecida: o firmware acha o fim
    dec
    cmp start
    bcs @go
@ok:
    sta start
@go:
    sep #$20
    jmp request

.include "input.inc"

; ================================================================ estado do cartucho, uma vez por quadro
service:
    lda opening
    beq @open
    bit MSU_STATUS
    bvc @opened
@ret:
    rts
@opened:
    stz opening
    lda f:live                  ; o bloco vivo pode ser da faixa anterior: espera o proximo
    sta seq
    lda MSU_STATUS
    and #$08
    bne @error
    lda state
    cmp #ST_PLAY
    bne @ret
    jmp start_play
@error:                         ; arquivo que nao toca: pula, mas para se nenhum tocar
    inc errn
    lda errn
    cmp ord_n
    bcs @stop
    lda state
    cmp #ST_PLAY
    bne @stop
    jmp advance
@stop:
    jmp do_stop
@open:
    lda state
    beq @ret
    cmp #ST_PLAY
    bne @live
    lda MSU_STATUS
    and #$10
    beq @silent
    sta seen
    stz errn
    bra @live
@silent:
    lda seen
    bne @end
    dec wait
    bne @live
@end:
    jmp track_end
@live:
    lda f:live
    cmp seq
    beq @ret
    sta seq
    sta sp_i
    rep #$20
    lda f:live+1
    sta elapsed
    lda f:live+4
    sta spec_bars
    lda f:live+6
    sta spec_bars+2
    lda f:live+8
    sta spec_bars+4
    lda f:live+10
    sta spec_bars+6
    sep #$20
    lda f:live+3
    cmp #226
    bcc @bar
    lda #225
@bar:
    sta bar
    ; taxa em kHz (o firmware a escreve uma vez por segundo)
    rep #$20
    lda f:live_rate
    ldx #0
@k: cmp #1000
    bcc @kd
    sbc #1000
    inx
    bra @k
@kd:
    sep #$20
    txa
    sta khz
    rts

; a faixa acabou
track_end:
    lda repeat
    cmp #1
    bne advance
    lda cur_idx
    jmp play_from_start

; proxima faixa da ordem; no fim da lista, recomeca ou para
advance:
    lda cur_opos
    inc
    cmp ord_n
    bcc @go
    lda repeat
    cmp #2
    bne @stop
    lda #0
@go:
    jmp goto_order
@stop:
    jmp do_stop

clear_spec:
    ldx #6
@c: stz spec_bars,x
    stz spec_bars+1,x
    dex
    dex
    bpl @c
    rts

; ================================================================ laco por quadro (chamado pelo main depois do WAI)
player_frame:
    lda btn_t
    beq @nb
    dec btn_t
@nb:
    jsr read_joy
    jsr handle_input
    jsr service
    jmp ui_update
