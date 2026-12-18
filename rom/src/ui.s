; SNESAMP - texto em BG3 (buffer na WRAM, enviado ao VRAM por DMA no inicio do vblank) e telas do player (etapas 3 e 5)
.p816
.smart +
.include "hw.inc"
.import track_info, track_table, title_table
.importzp state, cur_idx, cursor, vol, mode, elapsed, ntracks
.export ui_init, ui_update, textbuf
.exportzp ui_dirty

TEXT_CELLS = 32 * 28
LIST_ROW   = 5                 ; 1a linha da lista
LIST_ROWS  = 20

.segment "ZEROPAGE"
ui_dirty: .res 1               ; 1 = o buffer mudou; ui_flush (ppu.s) envia ao VRAM
sig:      .res 8               ; ultimo estado desenhado (state, cur_idx, sec lo/hi, vol, mode, cursor, ntracks)
u_i:      .res 2
u_n:      .res 1
u_t:      .res 1
u_cnt:    .res 1
u_min:    .res 1
u_sec:    .res 1
u_rowoff: .res 2
u_secs:   .res 2
rec:      .res 3                ; ponteiro longo para o registro da faixa
str:      .res 3                ; ponteiro longo para o texto
u_idx:    .res 1
u_rows:   .res 1

.segment "BSS"
textbuf:  .res TEXT_CELLS * 2   ; tilemap do BG3: 1 palavra por celula (tile = ASCII - 32, paleta 1)

.segment "RODATA"
s_snesamp: .asciiz "SNESAMP"
s_vol:    .asciiz "VOL "
s_none:   .asciiz "NO TRACKS IN THIS ROM"
s_stop:   .asciiz "STOP "
s_play:   .asciiz "PLAY "
s_paus:   .asciiz "PAUS "
s_rep:    .asciiz "MODE:"
s_slash:  .asciiz " / "
; nomes dos modos (5 caracteres + zero)
s_modes:  .asciiz "OFF  "
          .asciiz "ONE  "
          .asciiz "ALL  "
          .asciiz "SHUF "
          .asciiz "SH+AL"

.segment "CODE"
.a8
.i16

ui_clear:
    rep #$20
    ldx #0
    lda #$0400                  ; tile 0 (espaco), paleta 1
@l: sta textbuf,x
    inx
    inx
    cpx #(TEXT_CELLS * 2)
    bne @l
    sep #$20
    rts

; A = ASCII, X = deslocamento no buffer (2 bytes por celula); avanca X. Fora de 32..127 vira '?'
put_char:
    sec
    sbc #32
    cmp #96
    bcc @ok
    lda #('?' - 32)
@ok:
    sta textbuf,x
    lda #$04
    sta textbuf+1,x
    inx
    inx
    rts

; A = 0..99, imprime 2 digitos
put_dec2:
    sta u_n
    lda #'0'
    sta u_t
@l: lda u_n
    cmp #10
    bcc @d
    sbc #10
    sta u_n
    inc u_t
    bra @l
@d: lda u_t
    jsr put_char
    lda u_n
    clc
    adc #'0'
    jmp put_char

; imprime o texto em [str] (ate o zero ou u_cnt caracteres) a partir de X
put_str:
    ldy #0
@l: lda [str],y
    beq @e
    jsr put_char
    iny
    dec u_cnt
    bne @l
@e: rts

; str = ponteiro (offset X0 = rotulo no banco da ROM), imprime ate 32 caracteres em X
.macro PUTLIT label
    rep #$20
    lda #.loword(label)
    sta str
    sep #$20
    lda #^label
    sta str+2
    lda #32
    sta u_cnt
    jsr put_str
.endmacro

; A = idx -> rec = registro da faixa
set_rec:
    rep #$20
    and #$00FF
    asl
    asl
    asl
    sta u_secs
    asl
    clc
    adc u_secs
    clc
    adc #.loword(track_table)
    sta rec
    sep #$20
    lda #^track_table
    sta rec+2
    rts

; rec -> str = titulo da faixa
set_title:
    ldy #20
    rep #$20
    lda [rec],y
    asl
    asl
    asl
    asl
    asl
    clc
    adc #.loword(title_table)
    sta str
    sep #$20
    lda #^title_table
    sta str+2
    rts

; A = segundos (16 bits via u_secs), imprime mm:ss em X
put_time:
    stz u_min
@dv:
    rep #$20
    lda u_secs
    cmp #60
    bcc @dd
    sbc #60
    sta u_secs
    sep #$20
    inc u_min
    bra @dv
@dd:
    sep #$20
    lda u_secs
    sta u_sec
    lda u_min
    cmp #100
    bcc @m
    lda #99
@m: jsr put_dec2
    lda #':'
    jsr put_char
    lda u_sec
    jmp put_dec2

; ---------------------------------------------------------------- lista (estatica: numero, titulo, duracao)
draw_list:
    lda ntracks
    cmp #(LIST_ROWS + 1)
    bcc @n
    lda #LIST_ROWS
@n: sta u_rows                    ; quantas linhas
    lda u_rows                  ; sta nao mexe nos flags
    beq @fim
    rep #$20
    stz u_i
    sep #$20
@row:
    lda u_i
    jsr set_rec
    rep #$20
    lda u_i
    clc
    adc #LIST_ROW
    asl
    asl
    asl
    asl
    asl
    asl
    sta u_rowoff
    clc
    adc #(2 * 2)                ; coluna 2: numero
    tax
    sep #$20
    lda u_i
    inc
    jsr put_dec2
    jsr set_title
    rep #$20
    lda u_rowoff
    clc
    adc #(5 * 2)                ; coluna 5: titulo (21 caracteres)
    tax
    sep #$20
    lda #21
    sta u_cnt
    jsr put_str
    ldy #18
    rep #$20
    lda [rec],y
    sta u_secs
    lda u_rowoff
    clc
    adc #(27 * 2)               ; coluna 27: mm:ss
    tax
    sep #$20
    jsr put_time
    rep #$20
    inc u_i
    lda u_i
    sep #$20
    cmp u_rows
    beq @fim
    jmp @row
@fim:
    rts

; marcadores da lista: coluna 0 = cursor '>', coluna 1 = '*' na faixa que toca
draw_markers:
    lda ntracks
    cmp #(LIST_ROWS + 1)
    bcc @n
    lda #LIST_ROWS
@n: sta u_rows
    lda u_rows
    beq @fim
    stz u_i
@row:
    rep #$20
    lda u_i
    and #$00FF
    clc
    adc #LIST_ROW
    asl
    asl
    asl
    asl
    asl
    asl
    tax
    sep #$20
    lda u_i
    cmp cursor
    beq @cur
    lda #' '
    bra @c0
@cur:
    lda #'>'
@c0:
    jsr put_char
    lda u_i
    cmp cur_idx
    bne @sp
    lda state
    beq @sp                     ; parado: sem asterisco
    lda #'*'
    bra @c1
@sp:
    lda #' '
@c1:
    jsr put_char
    inc u_i
    lda u_i
    cmp u_rows
    bne @row
@fim:
    rts

; ---------------------------------------------------------------- cabecalho (linhas 1 a 3)
draw_head:
    ; limpa as linhas 1 a 3 (os textos novos podem ser mais curtos que os antigos)
    rep #$20
    ldx #(1 * 64)
    lda #$0400
@cl: sta textbuf,x
    inx
    inx
    cpx #(4 * 64)
    bne @cl
    sep #$20
    ; linha 1: SNESAMP ... VOL nn
    ldx #(1 * 64 + 2)
    PUTLIT s_snesamp
    ldx #(1 * 64 + 2 * 25)
    PUTLIT s_vol
    lda vol
    jsr put_dec2
    lda ntracks
    bne @have
    ldx #(2 * 64 + 2)
    PUTLIT s_none
    rts
@have:
    ; linha 2: estado, numero e titulo da faixa atual
    ldx #(2 * 64 + 2)
    lda state
    beq @s0
    cmp #1
    beq @s1
    PUTLIT s_paus
    bra @st
@s0: PUTLIT s_stop
    bra @st
@s1: PUTLIT s_play
@st:
    ldx #(2 * 64 + 2 * 7)
    lda cur_idx
    inc
    jsr put_dec2
    lda cur_idx
    jsr set_rec
    jsr set_title
    ldx #(2 * 64 + 2 * 10)
    lda #22
    sta u_cnt
    jsr put_str
    ; linha 3: mm:ss / mm:ss  MODE:xxxxx
    ldx #(3 * 64 + 2)
    rep #$20
    lda elapsed
    sta u_secs
    sep #$20
    jsr put_time
    PUTLIT s_slash
    ldy #18
    rep #$20
    lda [rec],y
    sta u_secs
    sep #$20
    jsr put_time
    ldx #(3 * 64 + 2 * 18)
    PUTLIT s_rep
    ; nome do modo: s_modes + mode * 6
    lda mode
    sta u_n
    rep #$20
    lda u_n
    and #$00FF
    sta u_secs
    asl
    clc
    adc u_secs
    asl                         ; * 6
    clc
    adc #.loword(s_modes)
    sta str
    sep #$20
    lda #^s_modes
    sta str+2
    lda #5
    sta u_cnt
    jmp put_str

; ---------------------------------------------------------------- interface
ui_init:
    jsr ui_clear
    jsr draw_list
    lda #$FF
    sta sig
    lda #1
    sta ui_dirty
    rts

; chamada todo quadro: redesenha so o que mudou
ui_update:
    ; assinatura do estado exibido
    lda state
    cmp sig
    bne @chg
    lda cur_idx
    cmp sig+1
    bne @chg
    lda elapsed
    cmp sig+2
    bne @chg
    lda elapsed+1
    cmp sig+3
    bne @chg
    lda vol
    cmp sig+4
    bne @chg
    lda mode
    cmp sig+5
    bne @chg
    lda cursor
    cmp sig+6
    bne @chg
    rts
@chg:
    lda state
    sta sig
    lda cur_idx
    sta sig+1
    lda elapsed
    sta sig+2
    lda elapsed+1
    sta sig+3
    lda vol
    sta sig+4
    lda mode
    sta sig+5
    lda cursor
    sta sig+6
    jsr draw_head
    jsr draw_markers
    lda #1
    sta ui_dirty
    rts
