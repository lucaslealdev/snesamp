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
.ifdef MSU                      ; variante do sd2snes (player_msu.s, data_msu.s)
.import track_info, title_table, time_table
.importzp bar, khz, no_core
TITLE_MAX = 63
.else
.import track_info, track_table, title_table
.import mul16
.importzp pos_blk, mulA, mulB, mulR
.export ui_diag
.import diag, dg_w, dg_g, errs, underruns
.importzp rpos, rflags, wext
TITLE_MAX = 31
.endif
.importzp state, cur_idx, cursor, vol, mode, elapsed, ntracks, btn_i, btn_t, sp_i
.import spec_bars
.export ui_init, ui_update, textbuf, gfxbuf, oambuf, bar_h
.exportzp ui_dirty

TEXT_CELLS = 32 * 28
LIST_ROW   = 19                ; 1a linha da playlist
LIST_ROWS  = 8
D_TEXT = 1
D_GFX  = 2
D_OAM  = 4
; bit 5 = prioridade: no modo 1 com BG3 na frente, so os tiles do BG3 com prioridade ficam acima do BG1/BG2
ATTR_WHITE = $24               ; paleta 1: branco (faixa atual na playlist, titulo das janelas)
ATTR_ORANGE = $28
ATTR_GRAY = $2C
ATTR_GREEN = $30               ; paleta 4: verde do display (#00e000)
ATTR_LIME = $34                ; paleta 5: verde da playlist (#00ff00)
ATTR_LIGHT = $38               ; paleta 6: cinza claro (titulos)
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
l_len:    .res 1               ; item da playlist em foco (cursor): comprimento do titulo
l_off:    .res 1               ; deslocamento do letreiro do item em foco
l_tmr:    .res 1
mq_n:     .res 1               ; letreiro generico: comprimento do titulo
mq_w:     .res 1               ; largura da janela
mq_i:     .res 1               ; indice no texto virtual (titulo + separador)

.segment "BSS"
textbuf:  .res TEXT_CELLS * 2
gfxbuf:   .res TEXT_CELLS * 2  ; tilemap do BG1 (so as linhas 3 a 15 vao ao VRAM)
oambuf:   .res 544
bar_h:    .res 16              ; alturas atuais das barras, em pixels (0 a 56)

.segment "RODATA"
s_snesamp: .asciiz "SNESAMP"
.ifdef MSU
s_none:   .asciiz "NO MUSIC IN THIS FOLDER"
s_nocore: .asciiz "SNESAMP CORE NOT LOADED"
s_more:   .asciiz " MORE"
s_notime: .asciiz "--:--"
.else
s_none:   .asciiz "NO TRACKS IN THIS ROM"
.endif
s_playlist: .asciiz "PLAYLIST"
s_khz:    .asciiz "kHz"
mq_sep:   .byte "  ***  "      ; separador do letreiro circular (como no Winamp)
MQ_SEP = 7
MQ_SPEED = 10                  ; quadros por caractere
MQ_HOLD = 60                   ; pausa antes de comecar a rolar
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
    cmp #128
    bcs @hi
    sec
    sbc #32
    bcs @ok                     ; c >= 32
    bra @q
@hi:
    cmp #160
    bcc @q                      ; 128..159: sem glifo
    sec
    sbc #64                     ; Latin-1 0xA0-0xFF: tiles 96 a 191
    bra @ok
@q: lda #('?' - 32)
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

.ifdef MSU
set_rec:                        ; A = idx -> rec = titulo, u_secs = duracao (0 = desconhecida)
    phx
    rep #$20
    and #$00FF
    asl
    tax
    lda f:time_table,x
    sta u_secs
    txa
    asl
    asl
    asl
    asl
    asl                         ; idx * 64
    clc
    adc #.loword(title_table)
    sta rec
    sep #$20
    lda #^title_table
    sta rec+2
    plx
    rts

set_title:                      ; rec -> str = titulo
    ldy rec
    sty str
    lda rec+2
    sta str+2
    rts
.else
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
.endif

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

; ================================================================ display
; tempo decorrido em digitos de 7 segmentos (BG1, 8x16) nas colunas 3-4 : 6-7, linhas 4 e 5
draw_time:
    lda ntracks
    beq @fim
    rep #$20
    lda elapsed
    sta u_secs
    sep #$20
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
@m: ldx #(4 * 64 + 3 * 2)
    jsr big2
    lda #GA_SKIN
    sta u_gattr
    lda #T_COLON
    sta gfxbuf,x
    lda u_gattr
    sta gfxbuf+1,x
    lda #(T_COLON + 1)
    sta gfxbuf+64,x
    lda u_gattr
    sta gfxbuf+65,x
    inx
    inx
    lda u_sec
    jsr big2
@fim:
    rts

; A = 0..99 -> 2 digitos grandes em X (linha de cima; a de baixo e X + 64); avanca X
big2:
    sta u_n
    stz u_t
@l: lda u_n
    cmp #10
    bcc @d
    sbc #10
    sta u_n
    inc u_t
    bra @l
@d: lda u_t
    jsr big1
    lda u_n
big1:
    asl
    clc
    adc #T_DIG0
    sta gfxbuf,x
    inc
    sta gfxbuf+64,x
    lda #GA_SKIN
    sta gfxbuf+1,x
    sta gfxbuf+65,x
    inx
    inx
    rts

draw_display:
    CLEARROWS 4, 7              ; linhas 4 a 10
    CLEARROWS 14, 1
    lda #ATTR_GRAY
    sta u_attr
    TXTPOS 14, 12
    PUTLIT s_vol
    lda #ATTR_LIGHT
    sta u_attr
    TXTPOS 14, 25
    lda vol
    jsr put_dec2
    lda ntracks
    bne @have
    lda #ATTR_GREEN
    sta u_attr
.ifdef MSU
    TXTPOS 10, 4                ; abaixo do espectro
    lda no_core
    beq @empty
    PUTLIT s_nocore
    rts
@empty:
.else
    TXTPOS 5, 3
.endif
    PUTLIT s_none
    rts
@have:
    jsr draw_time
    lda cur_idx
    jsr set_rec
    lda #ATTR_GREEN
    sta u_attr
    ; linha 7: /mm:ss NNkHz
    TXTPOS 7, 2
    lda #'/'
    jsr put_char
.ifdef MSU
    ldy u_secs
    bne @known
    PUTLIT s_notime
    bra @sp
@known:
    jsr put_time
@sp:
    lda #' '
    jsr put_char
    lda khz
    beq @nokhz
.else
    ldy #18
    rep #$20
    lda [rec],y
    sta u_secs
    sep #$20
    jsr put_time
    lda #' '
    jsr put_char
    ldy #6
    rep #$20
    lda [rec],y
    lsr
    lsr
    lsr
    lsr
    lsr
    lsr
    lsr                         ; pitch / 128 = kHz
    sep #$20
.endif
    jsr put_dec_nz
    PUTLIT s_khz
.ifdef MSU
@nokhz:
.endif
    ; linha 8: nn/nn MODO
    TXTPOS 8, 2
    lda cur_idx
    inc
    jsr put_dec2
    lda #'/'
    jsr put_char
    lda ntracks
    jsr put_dec2
    lda #' '
    jsr put_char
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
.ifdef MSU
    jsr put_more
.endif
    ; linha 10: titulo, sempre rolando (draw_marquee)
    jsr set_title
    jsr str_len
    sta m_len
    stz m_off
    lda #MQ_HOLD
    sta m_tmr
    jmp draw_title

; letreiro circular: escreve mq_w caracteres do texto virtual (titulo [str], mq_n caracteres, + "  ***  ") a partir do
; indice A, em X, com u_attr. Titulo vazio: so espacos.
mq_draw:
    sta mq_i
    lda mq_w
    sta u_cnt
@l: lda mq_n
    beq @sp
    lda mq_i
    cmp mq_n
    bcs @sep
    rep #$20                    ; Y de 16 bits: zera o byte alto (TAY copia o B tambem)
    and #$00FF
    tay
    sep #$20
    lda [str],y
    bra @put
@sep:
    sec
    sbc mq_n
    phx
    rep #$20
    and #$00FF
    tax
    sep #$20
    lda f:mq_sep,x
    plx
    bra @put
@sp:
    lda #' '
@put:
    jsr put_char
    inc mq_i
    lda mq_n
    clc
    adc #MQ_SEP
    cmp mq_i
    bne @nw
    stz mq_i
@nw:
    dec u_cnt
    bne @l
    rts

; [str] -> A = comprimento (ate TITLE_MAX)
str_len:
    ldy #0
@l: lda [str],y
    beq @e
    iny
    cpy #TITLE_MAX
    bne @l
@e: tya
    rts

; linha 10: titulo da faixa que toca, 28 colunas, rolando sempre (letreiro circular)
draw_title:
    lda cur_idx
    jsr set_rec
    jsr set_title
    lda m_len
    sta mq_n
    lda #28
    sta mq_w
    lda #ATTR_GREEN
    sta u_attr
    TXTPOS 10, 2
    lda m_off
    jmp mq_draw

; anda 1 caractere a cada MQ_SPEED quadros; volta ao inicio depois de titulo + separador
draw_marquee:
    lda ntracks
    beq @no
    dec m_tmr
    bne @no
    lda #MQ_SPEED
    sta m_tmr
    inc m_off
    lda m_len
    clc
    adc #MQ_SEP
    cmp m_off
    bne @draw
    stz m_off
@draw:
    jsr draw_title
    lda #D_TEXT
    tsb ui_dirty
@no:
    rts

; item em foco na playlist: rola so se o titulo passar das 17 colunas, com pausa no comeco
list_focus_reset:
    lda #MQ_HOLD
    sta l_tmr
    stz l_off
    stz l_len
    lda ntracks
    beq @e
    lda cursor
    jsr set_rec
    jsr set_title
    jsr str_len
    sta l_len
@e: rts

list_marquee:
    lda l_len
    cmp #18
    bcc @no
    dec l_tmr
    bne @no
    lda #MQ_SPEED
    sta l_tmr
    inc l_off
    lda l_len
    clc
    adc #MQ_SEP
    cmp l_off
    bne @draw
    stz l_off
    lda #MQ_HOLD                ; de volta ao comeco: pausa de novo
    sta l_tmr
@draw:
    lda cursor
    jsr set_rec
    jsr set_title
    lda l_len
    sta mq_n
    lda #17
    sta mq_w
    lda cursor                  ; cor da linha: branca se for a faixa que toca
    cmp cur_idx
    bne @g
    lda state
    beq @g
    lda #ATTR_WHITE
    bra @a
@g: lda #ATTR_LIME
@a: sta u_attr
    rep #$20
    lda cursor
    sec
    sbc list_top
    and #$00FF
    clc
    adc #LIST_ROW
    asl
    asl
    asl
    asl
    asl
    asl
    clc
    adc #(6 * 2)
    tax
    sep #$20
    lda l_off
    jsr mq_draw
    lda #D_TEXT
    tsb ui_dirty
@no:
    rts

; ================================================================ playlist (linhas 19 a 26): "nn. titulo  mm:ss"
draw_list_full:
    CLEARROWS LIST_ROW, LIST_ROWS
    stz u_i
@row:
    lda list_top
    clc
    adc u_i
    cmp ntracks
    bcs @fim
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
    clc
    adc #(2 * 2)
    tax
    sep #$20
    lda #ATTR_LIME
    sta u_attr
    lda list_top
    clc
    adc u_i
    inc
    jsr put_dec2
    lda #'.'
    jsr put_char
    jsr set_title
    rep #$20
    lda u_rowoff
    clc
    adc #(6 * 2)
    tax
    sep #$20
    lda #17
    sta u_cnt
    jsr put_str
.ifdef MSU
    ldy u_secs
    beq @notime
    rep #$20
.else
    ldy #18
    rep #$20
    lda [rec],y
    sta u_secs
.endif
    lda u_rowoff
    clc
    adc #(25 * 2)
    tax
    sep #$20
    jsr put_time
.ifdef MSU
@notime:
.endif
    inc u_i
    lda u_i
    cmp #LIST_ROWS
    bne @row
@fim:
    jmp draw_markers

; cor de cada linha visivel: branca na faixa que toca, verde nas outras (so troca os atributos das colunas 2 a 29)
draw_markers:
    stz u_i
@row:
    lda list_top
    clc
    adc u_i
    cmp ntracks
    bcs @fim
    cmp cur_idx
    bne @g
    lda state
    beq @g
    lda #ATTR_WHITE
    bra @a
@g: lda #ATTR_LIME
@a: sta u_attr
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
    clc
    adc #(2 * 2 + 1)            ; byte alto (atributo) da coluna 2
    tax
    sep #$20
    ldy #28
    lda u_attr
@c: sta textbuf,x
    inx
    inx
    dey
    bne @c
    inc u_i
    lda u_i
    cmp #LIST_ROWS
    bne @row
@fim:
    rts

; barra azul do cursor: sprites 2 a 29 (28 x 8 px, colunas 2 a 29) na linha do cursor, atras do texto
put_cursor:
    lda ntracks
    bne @on
    lda #$F0
    bra @y
@on:
    lda cursor
    sec
    sbc list_top
    clc
    adc #LIST_ROW
    asl
    asl
    asl
    dec                         ; o sprite aparece uma linha abaixo de Y
@y: sta u_n
    ldx #8                      ; sprite 2
    lda #16
    sta u_t
@s: lda u_t
    sta oambuf,x
    lda u_n
    sta oambuf+1,x
    stz oambuf+2,x              ; tile 0 (barra)
    lda #$20                    ; prioridade 2 (acima da moldura, abaixo do texto), paleta 0
    sta oambuf+3,x
    lda u_t
    clc
    adc #8
    sta u_t
    inx
    inx
    inx
    inx
    cpx #(30 * 4)
    bne @s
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

gfx_icon:                       ; icone de estado na coluna 2, linha 4
    lda #GA_SKIN
    sta u_gattr
    lda state
    rep #$20
    and #$00FF
    tax
    sep #$20
    lda f:st_tile,x
    ldx #(4 * 64 + 2 * 2)
    jmp put_tile

gfx_vol:                        ; barra de volume: 8 tiles em (16..23, 14), 2 niveis por tile
    ldx #(14 * 64 + 16 * 2)
    stz u_i
@l: lda u_i
    cmp #5
    bcc @gr
    cmp #7
    bcc @ye
    lda #$1C                    ; vermelho (paleta 7)
    bra @at
@ye: lda #$14                   ; amarelo (paleta 5)
    bra @at
@gr: lda #$10                   ; verde (paleta 4)
@at: sta u_gattr
    lda u_i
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
@e: lda #0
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

.ifdef MSU
calc_knob:                      ; knob_x = 8 + posicao dada pelo firmware (0 a 225)
    lda state
    beq @z
    lda bar
@z: clc
    adc #8
    sta knob_x
    rts
.else
; ================================================================ marcador da barra de busca
; knob_x = 8 + pos_blk * 225 / blocos da faixa (usa 16 bits altos quando a faixa tem mais de 65535 blocos)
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
    lda #225
    sta mulB
    jsr mul16                   ; mulR = P * 225
    lda mulR
    sta dvn
    lda mulR+2
    sta dvn+2
    jsr div32
    lda dvn
    cmp #226
    bcc @ok
    lda #225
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
.endif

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
    lda #ATTR_LIGHT
    sta u_attr
    TXTPOS 1, 12                ; linha 1: a linha 0 cai no overscan (cortada no Mesen e em TVs)
    PUTLIT s_snesamp
    TXTPOS 17, 12
    PUTLIT s_playlist
    lda #$FF
    sta sig
    sta lsig
    jsr draw_display
    jsr draw_list_full
    jsr gfx_icon
    jsr gfx_vol
    jsr gfx_buttons
    jsr calc_knob
    jsr put_knob
    jsr put_cursor
    jsr list_focus_reset
    lda #(D_TEXT | D_GFX | D_OAM)
    sta ui_dirty
    rts

.ifdef MSU
; linha 9, "+nnn MORE": musicas da pasta que nao couberam na lista
put_more:
    rep #$20
    lda f:track_info+9
    beq @no
    cmp #1000
    bcc @n
    lda #999
@n: ldy #0
@h: cmp #100
    bcc @t
    sbc #100
    iny
    bra @h
@t: sta u_secs
    sep #$20
    lda #ATTR_GRAY
    sta u_attr
    TXTPOS 9, 2
    lda #'+'
    jsr put_char
    tya
    beq @small
    clc
    adc #'0'
    jsr put_char
    lda u_secs
    jsr put_dec2
    bra @txt
@small:
    lda u_secs
    jsr put_dec_nz
@txt:
    PUTLIT s_more
    rts
.a16
@no:
    sep #$20
    rts
.else
; Linha de diagnostico (L+R), linha 16: "Eee Uuu Rfrrr Wwwww=xxxx Ggggg" em hexadecimal
;   E = erros de porta do 65816 (timeout do eco, checksum da posicao)   U = subfluxos
;   R = flags do driver (2 = tocando, 1 = subfluxo) e posicao de leitura (12 bits)
;   W = blocos recebidos pelo driver = blocos enviados pelo 65816 (iguais, ou 1 de diferenca no meio do envio; EEEE = driver nao respondeu)
;   G = leituras da porta 0 que o driver rejeitou na leitura dupla (so acontece em console real)
.macro DCH c
    lda #c
    jsr put_char
.endmacro
.macro DHX addr
    lda addr
    jsr put_hex2
.endmacro
ui_diag:
    lda diag
    bne @on
    rts
@on:
    bpl @draw
    stz diag
    CLEARROWS 16, 1
    bra @dirty
@draw:
    lda u_attr
    pha
    lda #ATTR_WHITE
    sta u_attr
    TXTPOS 16, 1
    DCH 'E'
    DHX errs
    DCH ' '
    DCH 'U'
    DHX underruns
    DCH ' '
    DCH 'R'
    lda rflags
    jsr put_hex1
    lda rpos+1
    jsr put_hex1
    DHX rpos
    DCH ' '
    DCH 'W'
    DHX dg_w+1
    DHX dg_w
    DCH '='
    DHX wext+1
    DHX wext
    DCH ' '
    DCH 'G'
    DHX dg_g+1
    DHX dg_g
    pla
    sta u_attr
@dirty:
    lda #D_TEXT
    tsb ui_dirty
    rts

put_hex2:
    pha
    lsr
    lsr
    lsr
    lsr
    jsr put_hex1
    pla
put_hex1:
    and #$0F
    cmp #10
    bcc @d
    adc #6                      ; C = 1: +7 ('A' - '9' - 1)
@d: adc #'0'
    jmp put_char
.endif

; marcador da busca nos sprites 0 e 1 (tiles 1 e 2, prioridade 3)
put_knob:
    lda ntracks
    beq @hide
    lda knob_x
    sta oambuf
    clc
    adc #8
    sta oambuf+4
    lda #95                     ; o sprite aparece uma linha abaixo de Y: linha 96 = topo da canaleta
    sta oambuf+1
    sta oambuf+5
    lda #1
    sta oambuf+2
    inc
    sta oambuf+6
    lda #$30
    sta oambuf+3
    sta oambuf+7
    rts
@hide:
    lda #$F0
    sta oambuf+1
    sta oambuf+5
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
.ifdef MSU
    lda khz
    cmp sig+6
    bne @disp
.endif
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
    lda #D_GFX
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
.ifdef MSU
    lda khz
    sta sig+6
.endif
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
    jsr list_focus_reset
    jsr put_cursor
    lda #(D_TEXT | D_OAM)
    tsb ui_dirty
    bra @btn
@lmk:
    jsr @lsave
    jsr draw_list_full
    jsr list_focus_reset
    jsr put_cursor
    lda #(D_TEXT | D_OAM)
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
    jsr list_marquee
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
    jsr put_knob
    lda #D_OAM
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
