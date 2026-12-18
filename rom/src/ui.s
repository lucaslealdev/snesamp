; SNESAMP - interface estilo Winamp (etapa 6).
;   BG3 (2 bpp)  : texto, buffer textbuf na WRAM          -> VRAM $0800
;   BG1 (4 bpp)  : dinamicos: espectro, icone de estado, botoes, barra de busca, volume (gfxbuf) -> VRAM $0000
;   BG2 (4 bpp)  : moldura estatica (skin_map.bin)         -> VRAM $0400
;   sprite 0     : marcador da barra de busca (oambuf)
; Os buffers vao ao VRAM/OAM por DMA no inicio do vblank (ui_flush em ppu.s), so os trechos que mudaram (bits de ui_dirty).
.p816
.smart +
.include "hw.inc"
.include "skin.inc"
.import track_info, track_table, title_table
.import mul16
.importzp state, cur_idx, cursor, vol, mode, elapsed, ntracks, pos_blk, mulA, mulB, mulR, btn_i, btn_t, sp_i
.import spec_bars
.export ui_init, ui_update, textbuf, gfxbuf, oambuf, bar_h
.exportzp ui_dirty

TEXT_CELLS = 32 * 28
LIST_ROW   = 17                ; 1a linha da playlist
LIST_ROWS  = 10
D_TEXT = 1
D_GFX  = 2
D_OAM  = 4
; bit 5 = prioridade: no modo 1 com BG3 na frente, so os tiles do BG3 com prioridade ficam acima do BG1/BG2
ATTR_WHITE = $24
ATTR_ORANGE = $28
ATTR_GRAY = $2C
ATTR_GREEN = $30
ATTR_YELLOW = $34
GA_SKIN = $08                  ; atributo BG1: paleta 2 (moldura)
GA_PRESSED = $0C               ; paleta 3 (claro/escuro trocados)

.segment "ZEROPAGE"
ui_dirty: .res 1
u_attr:   .res 1               ; atributo do texto (paleta) usado por put_char
u_gattr:  .res 1               ; atributo do tile no BG1
list_top: .res 1
sig:      .res 8               ; assinatura do display: state, cur_idx, elapsed lo/hi, vol, mode, ntracks, btn_t
lsig:     .res 4               ; assinatura da lista: list_top, cursor, cur_idx, state
u_i:      .res 2
u_n:      .res 1
u_t:      .res 1
u_cnt:    .res 1
u_min:    .res 1
u_sec:    .res 1
u_rowoff: .res 2
u_secs:   .res 2
rec:      .res 3
str:      .res 3
u_rows:   .res 1
last_sp:  .res 2
bars_on:  .res 1
knob_x:   .res 1
tb:       .res 3
dvn:      .res 4               ; divisao 32/16
dvd:      .res 2
dvr:      .res 2
p_sh:     .res 2
rb8:      .res 1
col:      .res 1
lvl:      .res 1
fillv:    .res 1
bar_ctr:  .res 1
m_len:    .res 1               ; titulo atual: comprimento
m_off:    .res 1               ; primeiro caractere exibido (letreiro)
m_tmr:    .res 1
m_dir:    .res 1

.segment "BSS"
textbuf:  .res TEXT_CELLS * 2
gfxbuf:   .res TEXT_CELLS * 2  ; tilemap do BG1 (so as linhas 3 a 15 vao ao VRAM)
oambuf:   .res 544
bar_h:    .res 16              ; alturas atuais das barras, em pixels (0 a 56)

.segment "RODATA"
s_snesamp: .asciiz "SNESAMP"
s_none:   .asciiz "NO TRACKS IN THIS ROM"
s_slash:  .asciiz "/ "
s_khz:    .asciiz " kHz"
s_trk:    .asciiz "TRK "
s_mode:   .asciiz "MODE:"
s_vol:    .asciiz "VOL"
s_modes:  .asciiz "OFF  "
          .asciiz "ONE  "
          .asciiz "ALL  "
          .asciiz "SHUF "
          .asciiz "SH+AL"
btn_tile: .byte T_BTN_PREV, T_BTN_PLAY, T_BTN_PAUSE, T_BTN_STOP, T_BTN_NEXT
st_tile:  .byte T_ST_STOP, T_ST_PLAY, T_ST_PAUSE
.include "skin_bar.inc"

.segment "CODE"
.a8
.i16

; ================================================================ texto
; A = ASCII, X = deslocamento no buffer; avanca X. Fora de 32..127 vira '?'
put_char:
    sec
    sbc #32
    cmp #96
    bcc @ok
    lda #('?' - 32)
@ok:
    sta textbuf,x
    lda u_attr
    sta textbuf+1,x
    inx
    inx
    rts

; A = 0..99, 2 digitos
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

; A = 0..99 sem zero a esquerda
put_dec_nz:
    cmp #10
    bcs put_dec2
    clc
    adc #'0'
    jmp put_char

put_str:                        ; [str] ate o zero ou u_cnt caracteres
    ldy #0
@l: lda [str],y
    beq @e
    jsr put_char
    iny
    dec u_cnt
    bne @l
@e: rts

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

.macro TXTPOS row, colm
    ldx #((row) * 64 + (colm) * 2)
.endmacro

; apaga (espaco, paleta branca) as linhas first..first+n-1 do texto
.macro CLEARROWS first, n
    rep #$20
    ldx #((first) * 64)
    lda #$2400
:   sta textbuf,x
    inx
    inx
    cpx #(((first) + (n)) * 64)
    bne :-
    sep #$20
.endmacro

set_rec:                        ; A = idx -> rec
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

set_title:                      ; rec -> str = titulo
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

put_time:                       ; u_secs -> mm:ss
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

; ================================================================ display (texto)
draw_time:                      ; linha 4: tempo decorrido (laranja)
    lda #ATTR_ORANGE
    sta u_attr
    TXTPOS 4, 3
    rep #$20
    lda elapsed
    sta u_secs
    sep #$20
    jmp put_time

draw_display:
    CLEARROWS 4, 7              ; linhas 4 a 10
    CLEARROWS 14, 1
    lda #ATTR_GRAY
    sta u_attr
    TXTPOS 14, 12
    PUTLIT s_vol
    lda #ATTR_WHITE
    sta u_attr
    TXTPOS 14, 25
    lda vol
    jsr put_dec2
    lda ntracks
    bne @have
    TXTPOS 5, 3
    PUTLIT s_none
    rts
@have:
    jsr draw_time
    lda cur_idx
    jsr set_rec
    ; linha 5: / duracao
    lda #ATTR_GRAY
    sta u_attr
    TXTPOS 5, 3
    PUTLIT s_slash
    ldy #18
    rep #$20
    lda [rec],y
    sta u_secs
    sep #$20
    jsr put_time
    ; linha 6: taxa em kHz = pitch / 128
    TXTPOS 6, 3
    ldy #6
    rep #$20
    lda [rec],y
    lsr
    lsr
    lsr
    lsr
    lsr
    lsr
    lsr
    sep #$20
    jsr put_dec_nz
    PUTLIT s_khz
    ; linha 7: TRK nn/nn
    TXTPOS 7, 3
    PUTLIT s_trk
    lda cur_idx
    inc
    jsr put_dec2
    lda #'/'
    jsr put_char
    lda ntracks
    jsr put_dec2
    ; linha 8: MODE:xxxxx
    TXTPOS 8, 3
    PUTLIT s_mode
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
    jsr put_str
    ; linha 10: titulo (branco); se tiver mais de 28 caracteres, rola (letreiro) em draw_marquee
    jsr set_title
    ldy #0
@len: lda [str],y
    beq @lend
    iny
    cpy #31
    bne @len
@lend:
    tya
    sta m_len
    stz m_off
    lda #60
    sta m_tmr
    stz m_dir
    jmp draw_title

; linha 10: 28 caracteres do titulo a partir de m_off
draw_title:
    lda cur_idx
    jsr set_rec
    jsr set_title
    rep #$20
    lda m_off
    and #$00FF
    clc
    adc str
    sta str
    sep #$20
    CLEARROWS 10, 1
    lda #ATTR_WHITE
    sta u_attr
    TXTPOS 10, 2
    lda #28
    sta u_cnt
    jmp put_str

; letreiro: titulo com mais de 28 caracteres anda 1 caractere a cada 12 quadros, para 1 s em cada ponta
draw_marquee:
    lda state
    beq @no
    lda m_len
    cmp #29
    bcc @no
    dec m_tmr
    bne @no
    lda #12
    sta m_tmr
    lda m_dir
    bne @back
    inc m_off
    lda m_len
    sec
    sbc #28                     ; ultimo deslocamento = comprimento - 28
    cmp m_off
    bne @draw
    lda #1
    sta m_dir
    lda #60
    sta m_tmr
    bra @draw
@back:
    stz m_off
    stz m_dir
    lda #60
    sta m_tmr
@draw:
    jsr draw_title
    lda #D_TEXT
    tsb ui_dirty
@no:
    rts

; ================================================================ lista com rolagem (linhas 16 a 27)
draw_list_full:
    CLEARROWS LIST_ROW, LIST_ROWS
    stz u_i
@row:
    lda list_top
    clc
    adc u_i
    cmp ntracks
    bcs @fim
    sta u_t                     ; idx (cuidado: put_dec2 usa u_t; recarregado abaixo)
    jsr set_rec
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
    sta u_rowoff
    sep #$20
    lda #ATTR_WHITE
    sta u_attr
    rep #$20
    lda u_rowoff
    clc
    adc #(4 * 2)
    tax
    sep #$20
    lda list_top
    clc
    adc u_i
    inc
    jsr put_dec2
    jsr set_title
    rep #$20
    lda u_rowoff
    clc
    adc #(7 * 2)
    tax
    sep #$20
    lda #17
    sta u_cnt
    jsr put_str
    lda #ATTR_GRAY
    sta u_attr
    ldy #18
    rep #$20
    lda [rec],y
    sta u_secs
    lda u_rowoff
    clc
    adc #(25 * 2)
    tax
    sep #$20
    jsr put_time
    inc u_i
    lda u_i
    cmp #LIST_ROWS
    bne @row
@fim:
    jmp draw_markers

; coluna 2 = cursor '>', coluna 3 = '*' na faixa que toca
draw_markers:
    stz u_i
@row:
    lda list_top
    clc
    adc u_i
    cmp ntracks
    bcs @fim
    sta u_n                     ; idx da linha (put_char nao usa u_n)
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
    adc #(2 * 2)
    tax
    sep #$20
    lda #ATTR_GREEN
    sta u_attr
    lda u_n
    cmp cursor
    beq @cur
    lda #' '
    bra @c0
@cur:
    lda #'>'
@c0:
    jsr put_char
    lda #ATTR_ORANGE
    sta u_attr
    lda u_i
    clc
    adc list_top
    cmp cur_idx
    bne @sp
    lda state
    beq @sp
    lda #'*'
    bra @c1
@sp:
    lda #' '
@c1:
    jsr put_char
    inc u_i
    lda u_i
    cmp #LIST_ROWS
    bne @row
@fim:
    rts

; ================================================================ elementos do BG1 (gfxbuf)
; X = offset (2 bytes por celula), A = tile; u_gattr = atributo alto
put_tile:
    sta gfxbuf,x
    lda u_gattr
    sta gfxbuf+1,x
    inx
    inx
    rts

gfx_icon:                       ; icone de estado em (1, 4)
    lda #GA_SKIN
    sta u_gattr
    lda state
    rep #$20
    and #$00FF
    tax
    sep #$20
    lda f:st_tile,x
    ldx #(4 * 64 + 1 * 2)
    jmp put_tile

gfx_vol:                        ; barra de volume: 8 tiles em (16..23, 14), 2 niveis por tile
    lda #GA_SKIN
    sta u_gattr
    ldx #(14 * 64 + 16 * 2)
    stz u_i
@l: lda u_i
    asl
    sta u_t                     ; 2*i
    lda vol
    sec
    sbc u_t                     ; vol - 2i (com sinal)
    bmi @e
    beq @e
    cmp #2
    bcs @f
    lda #T_VOL_HALF
    bra @p
@f: lda #T_VOL_FULL
    bra @p
@e: lda #T_VOL_EMPTY
@p: jsr put_tile
    inc u_i
    lda u_i
    cmp #8
    bne @l
    rts

gfx_buttons:                    ; 5 botoes de 2x2 tiles em (1 + 2b, 14)
    stz u_i
@b: lda #GA_SKIN
    sta u_gattr
    lda btn_t
    beq @np
    lda btn_i
    cmp u_i
    bne @np
    lda #GA_PRESSED
    sta u_gattr
@np:
    rep #$20
    lda u_i
    and #$00FF
    tax
    sep #$20
    lda f:btn_tile,x
    sta u_t                     ; 1o tile do botao (4 seguidos: TL, TR, BL, BR)
    lda u_i
    asl
    rep #$20
    and #$00FF
    asl                         ; *2 bytes por celula
    clc
    adc #(14 * 64 + 1 * 2)
    tax
    sep #$20
    lda u_t
    jsr put_tile
    lda u_t
    inc
    jsr put_tile
    rep #$20
    txa
    clc
    adc #(64 - 4)
    tax
    sep #$20
    lda u_t
    clc
    adc #2
    jsr put_tile
    lda u_t
    clc
    adc #3
    jsr put_tile
    inc u_i
    lda u_i
    cmp #5
    bne @b
    rts

gfx_seek:                       ; linha 12, colunas 1 a 30: preenchido ate o marcador
    lda #GA_SKIN
    sta u_gattr
    ldx #(12 * 64 + 1 * 2)
    stz u_i
@c: lda u_i                     ; coluna - 1
    asl
    asl
    asl                         ; * 8 (u_i < 30: cabe em 8 bits)
    clc
    adc #16                     ; x do fim do tile (coluna 1 comeca em x = 8)
    cmp knob_x
    bcs @n                      ; o tile termina depois do marcador: vazio
    lda #T_SEEKFILL
    bra @p
@n: lda #0
@p: jsr put_tile
    inc u_i
    lda u_i
    cmp #30
    bne @c
    rts

; espectro: 16 colunas x 7 linhas em (14..29, 3..9); alturas em pixels (0..56) com queda suave
gfx_bars:
    lda state
    cmp #1
    bne @zero
    ; alvo = nivel * 4 (limitado a 56); sobe direto, desce 3 px por atualizacao
    stz col
@t: lda col
    lsr
    rep #$20
    and #$00FF
    tax
    sep #$20
    lda spec_bars,x
    sta lvl
    lda col
    and #1
    bne @lo
    lda lvl
    lsr
    lsr
    lsr
    lsr
    bra @lv
@lo:
    lda lvl
    and #$0F
@lv:
    asl
    asl                         ; * 4
    cmp #57
    bcc @cap
    lda #56
@cap:
    sta lvl
    rep #$20
    lda col
    and #$00FF
    tax
    sep #$20
    lda bar_h,x
    cmp lvl
    bcc @up                     ; atual < alvo: sobe direto
    sec
    sbc #3
    bcs @dn
    lda #0
@dn:
    cmp lvl
    bcs @st                     ; ainda acima do alvo
@up:
    lda lvl
@st:
    sta bar_h,x
    inc col
    lda col
    cmp #16
    bne @t
    bra @draw
@zero:
    stz bars_on
    stz col
@z: rep #$20
    lda col
    and #$00FF
    tax
    sep #$20
    lda bar_h,x
    beq @zn
    sec
    sbc #4
    bcs @zs
    lda #0
@zs:
    sta bar_h,x
    lda #1
    sta bars_on
@zn:
    inc col
    lda col
    cmp #16
    bne @z
@draw:
    ; cada coluna: 7 palavras de bar_col[h] (h * 14 bytes) copiadas para gfxbuf, linhas 3 a 9, coluna 14 + c
    rep #$30
    ldy #0                      ; Y = 2 * c
@c: tya
    lsr
    tax
    lda bar_h,x
    and #$00FF
    sta u_secs
    asl
    asl
    asl
    asl                         ; 16 h
    sec
    sbc u_secs
    sbc u_secs                  ; 14 h
    tax
    lda f:bar_col,x
    sta gfxbuf + 3 * 64 + 14 * 2,y
    lda f:bar_col+2,x
    sta gfxbuf + 4 * 64 + 14 * 2,y
    lda f:bar_col+4,x
    sta gfxbuf + 5 * 64 + 14 * 2,y
    lda f:bar_col+6,x
    sta gfxbuf + 6 * 64 + 14 * 2,y
    lda f:bar_col+8,x
    sta gfxbuf + 7 * 64 + 14 * 2,y
    lda f:bar_col+10,x
    sta gfxbuf + 8 * 64 + 14 * 2,y
    lda f:bar_col+12,x
    sta gfxbuf + 9 * 64 + 14 * 2,y
    iny
    iny
    cpy #32
    bne @c
    sep #$20
    rts

; ================================================================ marcador da barra de busca
; knob_x = 8 + pos_blk * 232 / blocos da faixa (usa 16 bits altos quando a faixa tem mais de 65535 blocos)
calc_knob:
    lda #8
    sta knob_x
    lda ntracks
    beq @fim
    lda state
    beq @fim
    lda cur_idx
    jsr set_rec
    ldy #3
    lda [rec],y
    sta tb
    iny
    lda [rec],y
    sta tb+1
    iny
    lda [rec],y
    sta tb+2
    rep #$20
    lda tb+1
    beq @low
    lda pos_blk+1               ; faixa grande: usa blocos / 256
    sta mulA
    lda tb+1
    sta dvd
    bra @mul
@low:
    lda pos_blk
    sta mulA
    lda tb
    sta dvd
@mul:
    lda dvd
    beq @fim16
    lda #232
    sta mulB
    jsr mul16                   ; mulR = P * 232
    lda mulR
    sta dvn
    lda mulR+2
    sta dvn+2
    jsr div32
    lda dvn
    cmp #233
    bcc @ok
    lda #232
@ok:
    sep #$20
    clc
    adc #8
    sta knob_x
    rts
@fim16:
    sep #$20
@fim:
    rts

; dvn (32) / dvd (16) -> dvn = quociente (16 bits uteis); A16 na entrada
div32:
    stz dvr
    ldy #32
@l: asl dvn
    rol dvn+2
    rol dvr
    lda dvr
    cmp dvd
    bcc @n
    sbc dvd
    sta dvr
    inc dvn
@n: dey
    bne @l
    rts

; ================================================================ interface
ui_init:
    rep #$20
    ldx #0
    lda #$2400
@t: sta textbuf,x
    inx
    inx
    cpx #(TEXT_CELLS * 2)
    bne @t
    ldx #0
@g: stz gfxbuf,x
    inx
    inx
    cpx #(TEXT_CELLS * 2)
    bne @g
    ldx #0                      ; OAM: 128 sprites fora da tela
@o: lda #$F000
    sta oambuf,x
    stz oambuf+2,x
    inx
    inx
    inx
    inx
    cpx #512
    bne @o
@h: stz oambuf,x
    inx
    inx
    cpx #544
    bne @h
    sep #$20
    stz list_top
    stz bars_on
    stz last_sp
    stz last_sp+1
    lda #ATTR_WHITE
    sta u_attr
    TXTPOS 1, 1                 ; linha 1: a linha 0 cai no overscan (cortada no Mesen e em TVs)
    PUTLIT s_snesamp
    lda #$FF
    sta sig
    sta lsig
    jsr draw_display
    jsr draw_list_full
    jsr gfx_icon
    jsr gfx_vol
    jsr gfx_buttons
    jsr calc_knob
    jsr gfx_seek
    jsr put_knob
    lda #(D_TEXT | D_GFX | D_OAM)
    sta ui_dirty
    rts

; escreve o marcador no buffer de OAM (sprite 0)
put_knob:
    lda ntracks
    beq @hide
    lda knob_x
    sta oambuf
    lda #95                     ; o sprite aparece uma linha abaixo de Y: linha 96 = topo da canaleta
    sta oambuf+1
    stz oambuf+2
    lda #$30
    sta oambuf+3
    rts
@hide:
    lda #$F0
    sta oambuf+1
    rts

; chamada todo quadro depois de player_frame
ui_update:
    ; --- rolagem: o cursor precisa estar visivel
    lda ntracks
    beq @sig
    lda cursor
    cmp list_top
    bcs @below
    sta list_top
    bra @sig
@below:
    sec
    sbc list_top
    cmp #LIST_ROWS
    bcc @sig
    lda cursor
    sec
    sbc #(LIST_ROWS - 1)
    sta list_top
@sig:
    ; --- display: tempo, estado, volume, modo
    lda state
    cmp sig
    bne @disp
    lda cur_idx
    cmp sig+1
    bne @disp
    lda vol
    cmp sig+4
    bne @disp
    lda mode
    cmp sig+5
    bne @disp
    lda elapsed
    cmp sig+2
    bne @time
    lda elapsed+1
    cmp sig+3
    beq @list
@time:                          ; so o tempo mudou: redesenha a linha 4
    lda elapsed
    sta sig+2
    lda elapsed+1
    sta sig+3
    jsr draw_time
    lda #D_TEXT
    tsb ui_dirty
    bra @list
@disp:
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
    jsr draw_display
    jsr gfx_icon
    jsr gfx_vol
    lda #(D_TEXT | D_GFX)
    tsb ui_dirty
@list:
    ; --- lista
    lda list_top
    cmp lsig
    bne @lfull
    lda cursor
    cmp lsig+1
    bne @lmk
    lda cur_idx
    cmp lsig+2
    bne @lmk
    lda state
    cmp lsig+3
    bne @lmk
    bra @btn
@lfull:
    jsr @lsave
    jsr draw_list_full
    lda #D_TEXT
    tsb ui_dirty
    bra @btn
@lmk:
    jsr @lsave
    jsr draw_markers
    lda #D_TEXT
    tsb ui_dirty
    bra @btn
@lsave:
    lda list_top
    sta lsig
    lda cursor
    sta lsig+1
    lda cur_idx
    sta lsig+2
    lda state
    sta lsig+3
    rts
@btn:
    jsr draw_marquee
    ; --- botoes: o apertado volta ao normal quando btn_t chega a 0 (btn_t e decrementado em player_frame)
    lda btn_t
    cmp sig+7
    beq @seek
    sta sig+7
    jsr gfx_buttons
    lda #D_GFX
    tsb ui_dirty
@seek:
    ; --- barra de busca e marcador
    lda knob_x
    pha
    jsr calc_knob
    pla
    cmp knob_x
    beq @bars
    jsr gfx_seek
    jsr put_knob
    lda #(D_GFX | D_OAM)
    tsb ui_dirty
@bars:
    ; --- espectro (30 quadros por segundo: so quando o indice muda; parado, so a queda)
    lda state
    cmp #1
    bne @decay
    rep #$20
    lda sp_i
    cmp last_sp
    sta last_sp
    sep #$20
    beq @done
    jsr gfx_bars
    lda #D_GFX
    tsb ui_dirty
    rts
@decay:
    lda bars_on
    beq @idle
    jsr gfx_bars
    lda #D_GFX
    tsb ui_dirty
    rts
@idle:
    ; parado/pausado sem barras: garante que elas comecem a cair se havia alguma altura
    ldx #0
@ch: lda bar_h,x
    bne @any
    inx
    cpx #16
    bne @ch
@done:
    rts
@any:
    lda #1
    sta bars_on
    rts
