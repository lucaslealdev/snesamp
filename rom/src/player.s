; SNESAMP - player (etapas 1 a 5): streaming BRR pelo anel da ARAM, playlist, controles, relogio
; Protocolo com o driver SPC700: rom/spc/driver.s. Formato das tabelas: PLANO.md secao 3.
.p816
.smart +
.include "hw.inc"
.import track_info, track_table, title_table
.import init_ppu, load_text_screen, ui_init, ui_update
.export player_init, player_frame
.exportzp state, cur_idx, cursor, vol, mode, elapsed, ntracks, pos_blk, mulA, mulB, mulR, btn_i, btn_t, sp_i
.export spec_bars, mul16
.export mark, frames, underruns, errs, loops, fill_min, total_sent, order, pos_blk_dbg
.export diag, dg_w, dg_g
.exportzp rpos, rflags, wext
.import ui_diag

DRV_ADDR      = $0300
TARGET        = 1000            ; folga alvo no anel (blocos); anel = 1600
PREFILL       = 250
MAX_PER_FRAME = 40
VOL_DEFAULT   = 12
SEEK_SECS     = 10

JOY_B = $8000
JOY_Y = $4000
JOY_SELECT = $2000
JOY_START = $1000
JOY_UP = $0800
JOY_DOWN = $0400
JOY_LEFT = $0200
JOY_RIGHT = $0100
JOY_A = $0080
JOY_X = $0040
JOY_L = $0020
JOY_R = $0010

ST_STOP = 0
ST_PLAY = 1
ST_PAUSE = 2

.segment "ZEROPAGE"
; --- fluxo
src:       .res 3               ; proximo bloco a enviar (24 bits, endereco CPU)
left:      .res 3               ; blocos que faltam para o fim da faixa em streaming
seq:       .res 1               ; contador de sequencia dos pacotes (7 bits)
rpos:      .res 2               ; blocos consumidos (12 bits), lido do SPC700
rflags:    .res 1               ; bit0 = underrun, bit1 = tocando
r_lo:      .res 1
r_hi:      .res 1
r_chk:     .res 1
sent:      .res 1
fillv:     .res 2
wext:      .res 3               ; blocos enviados desde o RESTART
rext:      .res 3               ; blocos consumidos desde o PLAY (estendido a partir de rpos)
rprev:     .res 2
clk_r:     .res 3               ; rext na ultima atualizacao do relogio
warm:      .res 1
; --- faixa em streaming (carregada por load_track)
trk_start: .res 3
trk_blocks: .res 3
trk_pitch: .res 2
trk_hbps:  .res 2               ; meios-blocos por segundo = pitch/128*125
trk_kmask: .res 4               ; key_every - 1 (potencia de 2); sem keyframes = $FFFFFF
str_idx:   .res 1
; --- player
state:     .res 1
cur_idx:   .res 1               ; faixa que toca agora (para a tela e o relogio)
cur_opos:  .res 1               ; posicao dela em order[]
opos:      .res 1               ; posicao em order[] da faixa em streaming
cursor:    .res 1
vol:       .res 1
mode:      .res 1               ; 0 off, 1 uma, 2 todas, 3 aleatorio, 4 aleatorio + todas
repeat:    .res 1
shuffle:   .res 1
ord_n:     .res 1
ntracks:   .res 1
seed:      .res 2
str_done:  .res 1               ; 1 = marcador de fim ja enviado
need_adv:  .res 1               ; 1 = avanco para a proxima faixa adiado (fila de marcadores cheia)
pos_blk:   .res 4               ; bloco que toca agora, dentro da faixa
elapsed:       .res 2               ; segundos decorridos
sacc:      .res 2               ; acumulador de meios-blocos
hbps:      .res 2               ; trk_hbps da faixa que toca
seekblk:   .res 4
pausebk:   .res 4
bq_head:   .res 1
bq_tail:   .res 1
bq_n:      .res 1
play_idx:  .res 1
t0:        .res 2
t1:        .res 2
tk:        .res 4
xlo:       .res 2
xhi:       .res 2
klo:       .res 2
khi:       .res 2
cap:       .res 2
bnk:       .res 2
mulA:      .res 4
mulB:      .res 2
mulR:      .res 4
joy:       .res 2
joy_old:   .res 2
joy_new:   .res 2
rec:       .res 3
sh_i:      .res 1
sh_j:      .res 1
sh_m:      .res 1
sh_mask:   .res 1
bq_x:      .res 1
sp_n:      .res 2
sp_addr:   .res 3
sp_i:      .res 2               ; indice do quadro de espectro (tempo * 30)
sp_p:      .res 3
bo_i:      .res 1
btn_i:     .res 1               ; botao desenhado como apertado (0 prev, 1 play, 2 pause, 3 stop, 4 next)
btn_t:     .res 1               ; quadros restantes do realce

.segment "BSS"
mark:      .res 1               ; $5A = chegou ao laco principal
frames:    .res 2
underruns: .res 2
errs:      .res 1               ; timeouts de handshake / checksum de porta
loops:     .res 2
fill_min:  .res 2
total_sent: .res 2
pos_blk_dbg: .res 1
diag:      .res 1               ; linha de diagnostico (L+R): 0 desligada, 1 ligada, $80 apagar
dg_w:      .res 2               ; wtotal do driver (blocos recebidos); $EEEE = sem resposta
dg_g:      .res 2               ; leituras da porta 0 rejeitadas pelo driver
spec_bars: .res 8               ; 16 barras de 4 bits do quadro atual (formato da ROM: 8 bytes)
order:     .res 100             ; ordem de reproducao (indices de faixa)
bq:        .res 64              ; fila de fronteiras de faixa: 8 entradas de 8 bytes (w:3, idx, opos, pitch:2, -)

.segment "RODATA"
driver:    .incbin "driver.bin"
driver_end:
FINAL_SEQ .set ((driver_end - driver + 1) & $FF)
.if FINAL_SEQ = 0
FINAL_SEQ .set 1
.endif
rep_tbl:   .byte 0, 1, 2, 0, 2
shuf_tbl:  .byte 0, 0, 0, 1, 1

.segment "CODE"
.a8
.i16

; ================================================================ inicializacao
player_init:
    lda f:track_info+5
    cmp #100
    bcc @n
    lda #99
@n: sta ntracks
    rep #$20
    lda f:track_info+8
    sta seed
    lda #$FFFF
    sta fill_min
    sep #$20
    lda #VOL_DEFAULT
    sta vol
    stz mode
    stz repeat
    stz shuffle
    stz cursor
    stz state
    stz cur_idx
    jsr build_order
    jsr upload_driver
    jsr apply_vol
    jsr ui_init
    rts

; ================================================================ driver (IPL) e pacotes
upload_driver:
@w1: lda APU0
    cmp #$AA
    bne @w1
@w2: lda APU1
    cmp #$BB
    bne @w2
    ldx #DRV_ADDR
    stx APU2
    lda #$01
    sta APU1
    lda #$CC
    sta APU0
@w3: lda APU0
    cmp #$CC
    bne @w3
    ldx #0
@loop:
    lda f:driver,x
    sta APU1
    txa
    sta APU0
@w4: cmp APU0
    bne @w4
    inx
    cpx #(driver_end - driver)
    bne @loop
    ldx #DRV_ADDR               ; executa o driver: contador = ultimo + 2 (nunca 0)
    stx APU2
    stz APU1
    lda #FINAL_SEQ
    sta APU0
    sta seq
@rdy: lda APU3
    cmp #$C3
    bne @rdy
    rts

; A = byte esperado em APU0
wait_echo:
    ldx #0
@w: cmp APU0
    beq @ok
    dex
    bne @w
    inc errs
@ok:
    rts

send3:
    lda [src],y
    sta APU1
    iny
    lda [src],y
    sta APU2
    iny
    lda [src],y
    sta APU3
    iny
    lda seq
    inc a
    and #$7F
    sta seq
    sta APU0
    bra wait_echo

; A = comando, X = argumento de 16 bits
send_cmd:
    sta APU1
    stx APU2
    lda seq
    inc a
    and #$7F
    sta seq
    ora #$80
    sta APU0
    bra wait_echo

; Diagnostico: X = seletor do comando QUERY -> t0 = palavra devolvida pelo driver ($EEEE se a resposta nao veio).
; A resposta fica nas portas ate o proximo tique do driver (4 ms): le logo depois do eco e repete se o checksum falhar.
spc_query:
    stx t1
    ldy #3
@t: ldx t1
    lda #7
    jsr send_cmd
    lda APU1
    sta t0
    lda APU2
    sta t0+1
    eor t0
    eor #$A5
    cmp APU3
    beq @ok
    dey
    bne @t
    ldx #$EEEE
    stx t0
@ok:
    rts

apply_vol:                      ; MVOL = vol * 8 + vol / 2 (0..127)
    lda vol
    lsr
    sta t0
    lda vol
    asl
    asl
    asl
    clc
    adc t0
    rep #$20
    and #$00FF
    tax
    sep #$20
    lda #5
    jmp send_cmd

; ================================================================ envio de blocos
; um aperto: 3 bytes de [src],y nas portas 1-3, contador novo na porta 0, espera o eco (com limite)
.macro HS3
    lda [src],y
    sta APU1
    iny
    lda [src],y
    sta APU2
    iny
    lda [src],y
    sta APU3
    iny
    lda seq
    inc a
    and #$7F
    sta seq
    sta APU0
    ldx #0
:   cmp APU0
    beq :+
    dex
    bne :-
    inc errs
:
.endmacro

send_block:
    ldy #0
    HS3
    HS3
    HS3
    rep #$20
    lda src
    clc
    adc #9
    sta src
    cmp #$FFF8
    sep #$20
    bcc @nb
    rep #$20
    stz src
    sep #$20
    inc src+2
    bne @nb                     ; $FF + 1 = $00: ExHiROM continua no banco $41 (o $40 tem o cabecalho)
    lda #$41
    sta src+2
@nb:
    rep #$20
    inc wext
    bne @w1
    sep #$20
    inc wext+2
    rep #$20
@w1:
    inc total_sent
    lda left
    sec
    sbc #1
    sta left
    sep #$20
    lda left+2
    sbc #0
    sta left+2
    bne @ret
    rep #$20
    lda left
    sep #$20                    ; Z = (left == 0)
    bne @ret
    jsr advance_stream          ; fim da faixa em streaming
@ret:
    rts

; carrega trk_* da faixa A; calcula hbps
load_track:
    sta str_idx
    jsr set_rec
    ldy #0
@c: lda [rec],y                 ; +0..2 endereco, +3..5 blocos
    sta trk_start,y
    iny
    cpy #6
    bne @c
    ldy #6
    rep #$20
    lda [rec],y
    sta trk_pitch
    jsr calc_hbps
    sta trk_hbps
    ldy #16
    lda [rec],y                 ; key_every (potencia de 2) ou 0
    beq @none
    dec
    sta trk_kmask
    stz trk_kmask+2
    sep #$20
    rts
@none:
.a16
    lda #$FFFF
    sta trk_kmask
    lda #$00FF
    sta trk_kmask+2
    sep #$20
    rts

; A16 = pitch -> A16 = pitch/128*125
calc_hbps:
    lsr
    lsr
    lsr
    lsr
    lsr
    lsr
    lsr
    sta t1
    asl
    asl
    asl
    asl
    asl
    asl
    asl
    sec
    sbc t1
    sbc t1
    sbc t1
    rts

; A8 = idx -> rec (long) = registro da faixa
set_rec:
    rep #$20
    and #$00FF
    asl
    asl
    asl
    sta t0
    asl
    clc
    adc t0
    clc
    adc #.loword(track_table)
    sta rec
    sep #$20
    lda #^track_table
    sta rec+2
    rts

; ================================================================ aritmetica
; mulA (16) * mulB (16) -> mulR (32). Entra e sai em A16 (rep #$20 antes).
mul16:
    stz mulR
    stz mulR+2
    stz mulA+2
    ldy #16
@l: lsr mulB
    bcc @n
    lda mulR
    clc
    adc mulA
    sta mulR
    lda mulR+2
    adc mulA+2
    sta mulR+2
@n: asl mulA
    rol mulA+2
    dey
    bne @l
    rts

; tk (24 bits) -> sec, sacc usando hbps (meios-blocos por segundo)
blocks_to_time:
    rep #$20
    lda tk
    asl
    sta xlo
    lda tk+2
    rol
    sta xhi
    stz elapsed
@l: lda xhi
    bne @sub
    lda xlo
    cmp hbps
    bcc @done
@sub:
    lda xlo
    sec
    sbc hbps
    sta xlo
    bcs @c
    dec xhi
@c: inc elapsed
    bra @l
@done:
    lda xlo
    sta sacc
    sep #$20
    rts

; avanca o relogio ate rext: pos_blk, sec, sacc
advance_clock:
    rep #$20
    lda rext
    sec
    sbc clk_r
    sta t0                      ; N blocos
    beq @fim
    lda pos_blk
    clc
    adc t0
    sta pos_blk
    sep #$20
    lda pos_blk+2
    adc #0
    sta pos_blk+2
    rep #$20
    lda t0
    asl
    clc
    adc sacc
    sta sacc
@n: cmp hbps
    bcc @fim
    sec
    sbc hbps
    sta sacc
    inc elapsed
    lda sacc
    bra @n
@fim:
    lda rext
    sta clk_r
    sep #$20
    lda rext+2
    sta clk_r+2
    rts

; ================================================================ ordem de reproducao
; order[] = faixas nao marcadas "pular" (flags bit 0), embaralhadas por LCG se shuffle
build_order:
    stz ord_n
    lda ntracks
    bne @go
    rts
@go:
    stz bo_i
@i: lda bo_i
    jsr set_rec
    ldy #22
    lda [rec],y
    and #$01
    bne @skip
    rep #$20
    lda ord_n
    and #$00FF
    tax
    sep #$20
    lda bo_i
    sta order,x
    inc ord_n
@skip:
    inc bo_i
    lda bo_i
    cmp ntracks
    bne @i
    lda shuffle
    beq @fim
    lda ord_n
    cmp #2
    bcc @fim
    rep #$20
    lda f:track_info+8          ; semente guardada na ROM: o embaralhamento e reprodutivel
    sta seed
    sep #$20
    lda ord_n
    dec
    sta sh_i                    ; Fisher-Yates: i = n-1 ate 1
@sh:
    lda sh_i
    inc
    sta sh_m
    jsr rand_mod
    sta sh_j
    rep #$20
    lda sh_i
    and #$00FF
    tax
    lda sh_j
    and #$00FF
    tay
    sep #$20
    lda order,x
    pha
    lda order,y
    sta order,x
    pla
    sta order,y
    dec sh_i
    bne @sh
    lda state                   ; a faixa atual vai para o inicio
    beq @fim
    ldx #0
@f: lda order,x
    cmp cur_idx
    beq @sw
    inx
    cpx ord_n
    bne @f
    bra @fim
@sw:
    lda order
    pha
    lda order,x
    sta order
    pla
    sta order,x
@fim:
    rts

; sh_m (2..99) -> A = numero em [0, sh_m)  (LCG de 16 bits: seed = seed * 25173 + 13849, usa o byte alto)
rand_mod:
    lda sh_m
    dec
    sta sh_mask
    lsr
    ora sh_mask
    sta sh_mask
    lsr
    lsr
    ora sh_mask
    sta sh_mask
    lsr
    lsr
    lsr
    lsr
    ora sh_mask
    sta sh_mask                 ; menor 2^k - 1 >= m - 1
@try:
    rep #$20
    lda seed
    sta mulA
    lda #25173
    sta mulB
    jsr mul16
    lda mulR
    clc
    adc #13849
    sta seed
    sep #$20
    lda seed+1
    and sh_mask
    cmp sh_m
    bcs @try
    rts

; A8 = idx -> opos = posicao em order[] (0 se nao estiver)
find_opos:
    sta t0
    ldx #0
    lda ord_n
    beq @no
@l: lda order,x
    cmp t0
    beq @ok
    inx
    cpx ord_n
    bne @l
@no:
    lda #0
    rts
@ok:
    txa
    rts

; ================================================================ fila de fronteiras de faixa (para o relogio e a tela)
; entrada: w (3) = wext no fim da faixa anterior, idx ($FF = fim), opos, pitch (2)
bq_push:                        ; A = idx, t0+1 = opos, X = pitch
    pha
    stx t1
    lda bq_tail
    asl
    asl
    asl
    sta bq_x
    rep #$20
    lda bq_x
    and #$00FF
    tax
    lda wext
    sta bq,x
    sep #$20
    lda wext+2
    sta bq+2,x
    pla
    sta bq+3,x
    lda t0+1
    sta bq+4,x
    rep #$20
    lda t1
    sta bq+5,x
    sep #$20
    lda bq_tail
    inc
    and #$07
    sta bq_tail
    inc bq_n
    rts

; fim da faixa em streaming: escolhe a proxima (repeat/shuffle), avisa o SPC700 (MARK) e continua no mesmo anel
advance_stream:
    lda bq_n
    cmp #7
    bcc @ok
    lda #1
    sta need_adv
    rts
@ok:
    stz need_adv
    lda repeat
    cmp #1
    beq @same
    lda opos
    inc
    cmp ord_n
    bcc @take
    lda repeat
    cmp #2
    beq @wrap
    lda #1                      ; fim da playlist: marcador de fim (pitch 0 para o SPC700 e o relogio)
    sta str_done
    stz t0+1
    lda #$FF
    ldx #0
    jsr bq_push
    lda #6
    ldx #0
    jmp send_cmd
@wrap:
    lda #0
@take:
    sta opos
@same:
    rep #$20
    lda opos
    and #$00FF
    tax
    sep #$20
    lda order,x
    jsr load_track
    lda opos
    sta t0+1
    lda str_idx
    ldx trk_pitch
    jsr bq_push
    rep #$20
    lda trk_start
    sta src
    lda trk_blocks
    sta left
    sep #$20
    lda trk_start+2
    sta src+2
    lda trk_blocks+2
    sta left+2
    rep #$20
    inc loops
    sep #$20
    lda #6
    ldx trk_pitch
    jmp send_cmd

; ================================================================ posicionar o fluxo em um bloco da faixa carregada
; seekblk (24 bits) -> src, left
set_src:
    rep #$20
    lda seekblk
    sta klo
    lda seekblk+2
    and #$00FF
    sta khi
    lda trk_start
    sta mulA
    lda #7282                   ; lo / 9 = (lo * 7282) >> 16 (exato para multiplos de 9)
    sta mulB
    jsr mul16
    lda #7281
    sec
    sbc mulR+2
    sta cap                     ; blocos que cabem no 1o banco a partir do inicio da faixa
    lda khi
    bne @big
    lda klo
    cmp cap
    bcs @big
    lda klo                     ; dentro do 1o banco: lo + 9k
    asl
    asl
    asl
    clc
    adc klo
    clc
    adc trk_start
    sta src
    sep #$20
    lda trk_start+2
    sta src+2
    bra @left
.a16
@big:
    lda klo
    sec
    sbc cap
    sta klo
    lda khi
    sbc #0
    sta khi
    lda trk_start+2
    and #$00FF
    inc
    sta bnk
@lp:
    lda khi
    bne @sub
    lda klo
    cmp #7281
    bcc @fin
@sub:
    lda klo
    sec
    sbc #7281
    sta klo
    lda khi
    sbc #0
    sta khi
    inc bnk
    bra @lp
@fin:
    lda bnk
    cmp #$0100
    bcc @bk
    sbc #($100 - $41)           ; passou de $FF: segue em $41 (ExHiROM)
    sta bnk
@bk:
    lda klo
    asl
    asl
    asl
    clc
    adc klo
    sta src
    sep #$20
    lda bnk
    sta src+2
@left:
    rep #$20
    lda trk_blocks
    sec
    sbc seekblk
    sta left
    sep #$20
    lda trk_blocks+2
    sbc seekblk+2
    sta left+2
    rts

; ================================================================ comecar/retomar/parar
; A = idx da faixa, seekblk = bloco inicial (multiplo de key_every)
play_track:
    sta play_idx
    jsr load_track
    lda play_idx
    jsr find_opos
    sta opos
    sta cur_opos
    rep #$20
    lda trk_hbps
    sta hbps
    sep #$20
    lda #1
    ldx trk_pitch
    jsr send_cmd                ; RESTART
    rep #$20
    stz wext
    stz rext
    stz rprev
    stz clk_r
    sep #$20
    stz wext+2
    stz rext+2
    stz clk_r+2
    stz bq_head
    stz bq_tail
    stz bq_n
    stz str_done
    stz need_adv
    jsr set_src
@p: jsr send_block
    lda str_done
    bne @go
    rep #$20
    lda wext
    cmp #PREFILL
    sep #$20
    bcc @p
@go:
    lda #2
    ldx #0
    jsr send_cmd                ; PLAY
    jsr apply_vol
    lda play_idx
    sta cur_idx
    rep #$20
    lda seekblk
    sta pos_blk
    sta tk
    lda seekblk+2
    sta pos_blk+2
    sta tk+2
    jsr blocks_to_time
    sep #$20
    lda #ST_PLAY
    sta state
    lda #90
    sta warm
    rts

; posicao atual alinhada ao keyframe anterior -> seekblk (faixa cur_idx); deixa trk_* carregado
align_pos:
    lda cur_idx
    jsr load_track
    rep #$20
    lda trk_kmask
    eor #$FFFF
    and pos_blk
    sta seekblk
    lda trk_kmask+2
    eor #$FFFF
    and pos_blk+2
    sta seekblk+2
    sep #$20
    rts

do_pause:
    jsr align_pos
    rep #$20
    lda seekblk
    sta pausebk
    lda seekblk+2
    sta pausebk+2
    sep #$20
    lda #3
    ldx #0
    jsr send_cmd                ; STOP
    lda #ST_PAUSE
    sta state
    rts

do_resume:
    rep #$20
    lda pausebk
    sta seekblk
    lda pausebk+2
    sta seekblk+2
    sep #$20
    lda cur_idx
    jmp play_track

do_stop:
    lda #3
    ldx #0
    jsr send_cmd
    lda #ST_STOP
    sta state
    rep #$20
    stz pos_blk
    stz pos_blk+2
    stz elapsed
    stz sacc
    sep #$20
    rts

; volta a tocar da posicao atual (recuperacao de subfluxo)
resume_here:
    jsr align_pos
    lda cur_idx
    jmp play_track

; faixa em A, a partir do inicio
play_from_start:
    pha
    rep #$20
    stz seekblk
    stz seekblk+2
    sep #$20
    pla
    jmp play_track

; seek de +-SEEK_SECS segundos na faixa atual (A = 0: para tras, 1: para frente)
do_seek:
    pha
    lda cur_idx
    jsr load_track              ; trk_*: mascara de keyframe, blocos, hbps
    pla
    rep #$20
    bne @fwd
    lda elapsed
    sec
    sbc #SEEK_SECS
    bcs @tg
    lda #0
    bra @tg
@fwd:
    lda elapsed
    clc
    adc #SEEK_SECS
@tg:
    sta mulA
    lda trk_hbps
    sta mulB
    jsr mul16                   ; t * hbps
    lsr mulR+2
    ror mulR                    ; / 2 = bloco (24 bits)
    lda trk_kmask
    eor #$FFFF
    and mulR
    sta seekblk
    lda trk_kmask+2
    eor #$FFFF
    and mulR+2
    sta seekblk+2
    ; alem do fim da faixa? usa o ultimo keyframe (compara 24 bits)
    sep #$20
    lda seekblk+2
    cmp trk_blocks+2
    bcc @in16
    bne @past
    rep #$20
    lda seekblk
    cmp trk_blocks
    bcc @in16
    sep #$20
@past:
    rep #$20
    lda trk_blocks
    sec
    sbc #1
    sta t0
    sep #$20
    lda trk_blocks+2
    sbc #0
    sta t1
    stz t1+1
    rep #$20
    lda trk_kmask
    eor #$FFFF
    and t0
    sta seekblk
    lda trk_kmask+2
    eor #$FFFF
    and t1
    sta seekblk+2
    bra @in
@in16:
    rep #$20
@in:
    sep #$20
    lda state
    cmp #ST_PAUSE
    beq @paused
    lda cur_idx
    jmp play_track
@paused:                        ; pausado: so muda a posicao (a retomada comeca dela)
    rep #$20
    lda seekblk
    sta pausebk
    sta pos_blk
    sta tk
    lda seekblk+2
    sta pausebk+2
    sta pos_blk+2
    sta tk+2
    lda trk_hbps
    sta hbps
    jsr blocks_to_time
    sep #$20
    rts

; ================================================================ entrada
read_joy:
@busy:
    lda HVBJOY
    and #$01
    bne @busy
    rep #$20
    lda joy
    sta joy_old
    lda JOY1L
    sta joy
    eor joy_old
    and joy
    sta joy_new
    sep #$20
    rts

; testa botoes recem-apertados: A16 = mascara; Z=0 se algum
.macro FLASH n
    lda #n
    sta btn_i
    lda #8
    sta btn_t
.endmacro

.macro PRESSED mask
    rep #$20
    lda joy_new
    and #mask
    sep #$20
.endmacro

handle_input:
    lda ntracks
    bne @have
    rts
@have:
    PRESSED JOY_UP
    beq @n1
    lda cursor
    beq @n1
    dec cursor
@n1:
    PRESSED JOY_DOWN
    beq @n2
    lda cursor
    inc
    cmp ntracks
    bcs @n2
    sta cursor
@n2:
    PRESSED JOY_A
    beq @n3
    FLASH 1
    lda cursor
    jsr play_from_start
@n3:
    PRESSED JOY_B
    beq @n4
    lda state
    beq @bplay
    cmp #ST_PLAY
    bne @bres
    FLASH 2
    jsr do_pause
    bra @n4
@bres:
    FLASH 1
    jsr do_resume
    bra @n4
@bplay:
    FLASH 1
    lda cursor
    jsr play_from_start
@n4:
    PRESSED JOY_START
    beq @n5
    lda state
    beq @n5
    FLASH 3
    jsr do_stop
@n5:
    PRESSED JOY_R
    beq @n6
    lda ord_n
    beq @n6
    FLASH 4
    lda cur_opos
    inc
    cmp ord_n
    bcc @goR
    lda #0
@goR:
    jsr goto_order
@n6:
    PRESSED JOY_L
    beq @n7
    lda ord_n
    beq @n7
    FLASH 0
    lda cur_opos
    bne @pv
    lda ord_n
@pv:
    dec
    jsr goto_order
@n7:
    PRESSED JOY_X
    beq @n8
    lda vol
    cmp #15
    bcs @n8
    inc vol
    jsr apply_vol
@n8:
    PRESSED JOY_Y
    beq @n9
    lda vol
    beq @n9
    dec vol
    jsr apply_vol
@n9:
    PRESSED JOY_RIGHT
    beq @n10
    lda state
    beq @n10
    lda #1
    jsr do_seek
@n10:
    PRESSED JOY_LEFT
    beq @n11
    lda state
    beq @n11
    lda #0
    jsr do_seek
@n11:
    PRESSED JOY_SELECT
    beq @fim
    jsr next_mode
@fim:
    rts

; A = posicao em order[] -> toca essa faixa do inicio
goto_order:
    rep #$20
    and #$00FF
    tax
    sep #$20
    lda order,x
    jmp play_from_start

next_mode:
    lda shuffle
    sta t0
    lda mode
    inc
    cmp #5
    bcc @m
    lda #0
@m: sta mode
    rep #$20
    and #$00FF
    tax
    sep #$20
    lda f:rep_tbl,x
    sta repeat
    lda f:shuf_tbl,x
    sta shuffle
    cmp t0
    beq @fim                    ; so refaz a ordem se o aleatorio mudou
    jsr build_order
    lda cur_idx
    jsr find_opos
    sta cur_opos
    lda str_idx
    jsr find_opos
    sta opos
@fim:
    rts

; ================================================================ servico por quadro
read_spc:
    ldx #8
@t: lda APU1
    sta r_lo
    lda APU2
    sta r_hi
    lda APU3
    sta r_chk
    lda r_lo
    eor r_hi
    eor #$5A
    cmp r_chk
    beq @ok
    dex
    bne @t
    inc errs
    rts
@ok:
    lda r_hi
    lsr
    lsr
    lsr
    lsr
    sta rflags
    lda r_hi
    and #$0F
    sta rpos+1
    lda r_lo
    sta rpos
    rts

service:
    stz sent
    jsr read_spc
    lda rflags
    and #$01
    beq @nou
    lda str_done
    bne @nou                    ; fim da playlist: os dados acabam de proposito
    rep #$20
    inc underruns
    sep #$20
    jmp resume_here             ; o SPC700 silenciou: recomeca do keyframe atual
@nou:
    ; rext += (rpos - rprev) mod 4096
    rep #$20
    lda rpos
    sec
    sbc rprev
    and #$0FFF
    sta t0
    lda rpos
    sta rprev
    lda rext
    clc
    adc t0
    sta rext
    sep #$20
    lda rext+2
    adc #0
    sta rext+2
    ; fronteiras de faixa ja alcancadas pelo DSP
@bd:
    lda bq_n
    beq @clk
    lda bq_head
    asl
    asl
    asl
    sta bq_x
    rep #$20
    lda bq_x
    and #$00FF
    tax
    sep #$20
    lda rext+2
    cmp bq+2,x
    bcc @clk
    bne @due
    rep #$20
    lda rext
    cmp bq,x
    sep #$20
    bcc @clk
@due:
    jsr cross_boundary
    bra @bd
@clk:
    lda state
    cmp #ST_PLAY
    bne @feedchk
    jsr advance_clock
@feedchk:
    lda state
    cmp #ST_PLAY
    bne @done
    lda str_done
    bne @done
    lda need_adv
    beq @fill
    jsr advance_stream
    lda need_adv
    bne @done
@fill:
    rep #$20
    lda wext
    sec
    sbc rext
    sta fillv
    sep #$20
    lda warm
    beq @meas
    dec warm
    bra @feed
@meas:
    rep #$20
    lda fillv
    cmp fill_min
    bcs @nomin
    sta fill_min
@nomin:
    sep #$20
@feed:
    rep #$20
    lda fillv
    cmp #TARGET
    sep #$20
    bcs @done
    lda sent
    cmp #MAX_PER_FRAME
    bcs @done
    lda str_done
    bne @done
    lda need_adv
    bne @done
    inc sent
    jsr send_block
    rep #$20
    inc fillv
    sep #$20
    bra @feed
@done:
    rts

; X = deslocamento da entrada na fila (ja carregado em bq_x). Consome a fronteira que o DSP passou.
cross_boundary:
    rep #$20
    lda bq_x
    and #$00FF
    tax
    sep #$20
    lda bq+3,x
    cmp #$FF
    beq @end
    sta cur_idx
    lda bq+4,x
    sta cur_opos
    rep #$20
    lda bq+5,x
    jsr calc_hbps
    sta hbps
    lda bq,x
    sta clk_r
    stz pos_blk
    stz pos_blk+2
    stz elapsed
    stz sacc
    sep #$20
    lda bq+2,x
    sta clk_r+2
    bra @pop
@end:                           ; o fim da playlist chegou: o SPC700 ja parou
    lda #ST_STOP
    sta state
    rep #$20
    stz pos_blk
    stz pos_blk+2
    stz elapsed
    stz sacc
    sep #$20
@pop:
    lda bq_head
    inc
    and #$07
    sta bq_head
    dec bq_n
    rts

; ================================================================ laco por quadro (chamado pelo main depois do WAI)
player_frame:
    lda btn_t
    beq @nb
    dec btn_t
@nb:
    jsr read_joy
    rep #$20                    ; L+R juntos: liga/desliga a linha de diagnostico (o aperto que completa o par nao vale como L/R)
    lda joy
    and #(JOY_L | JOY_R)
    cmp #(JOY_L | JOY_R)
    bne @nd
    lda joy_new
    and #(JOY_L | JOY_R)
    beq @nd
    stz joy_new
    sep #$20
    lda diag
    beq @liga
    lda #$7F                    ; ligada -> $80 (ui_diag apaga a linha e zera)
@liga:
    inc
    sta diag
@nd:
    sep #$20
    jsr handle_input
    lda state
    cmp #ST_PLAY
    bne @ui
    jsr service
    jsr update_spectrum
@ui:
    jsr ui_update
    lda diag
    beq @fim
    bmi @dd
    lda frames
    and #$0F
    bne @fim                    ; 4 vezes por segundo
    ldx #0
    jsr spc_query
    ldx t0
    stx dg_w
    ldx #$18
    jsr spc_query
    ldx t0
    stx dg_g
@dd:
    jsr ui_diag
@fim:
    rts

; ================================================================ espectro (etapa 5.5)
; indice do quadro = tempo * 30 (tempo = elapsed + sacc / hbps); os 8 bytes do quadro vao para spec_bars.
update_spectrum:
    lda cur_idx
    jsr set_rec
    ldy #11
    rep #$20
    lda [rec],y
    sta sp_n                    ; quadros disponiveis
    ldy #8
    lda [rec],y
    sta sp_addr
    sep #$20
    ldy #10
    lda [rec],y
    sta sp_addr+2
    rep #$20
    lda sp_n
    beq @zero                   ; faixa sem espectro
    lda elapsed
    sta t0
    asl
    asl
    asl
    asl
    asl
    sec
    sbc t0
    sbc t0
    sta sp_i                    ; elapsed * 30
    lda sacc
    sta t0
    asl
    asl
    asl
    asl
    asl
    sec
    sbc t0
    sbc t0                      ; sacc * 30 (<= 60000)
@d: cmp hbps
    bcc @e
    sbc hbps
    inc sp_i
    bra @d
@e: lda sp_i
    cmp sp_n
    bcs @zero
    ; endereco = sp_addr + 8 * sp_i
    asl
    asl
    asl
    sta t0                      ; baixa 16 bits
    lda sp_i
    xba
    and #$00FF
    lsr
    lsr
    lsr
    lsr
    lsr                         ; sp_i >> 13
    sta t1
    lda sp_addr
    clc
    adc t0
    sta sp_p
    sep #$20
    lda sp_addr+2
    adc t1
    sta sp_p+2
    ldy #0
@c: lda [sp_p],y
    sta spec_bars,y
    iny
    cpy #8
    bne @c
    rts
.a16
@zero:
    sep #$20
    ldy #0
@z: lda #0
    sta spec_bars,y
    iny
    cpy #8
    bne @z
    rts
