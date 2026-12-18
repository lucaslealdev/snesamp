; SNESAMP - texto em BG3 (buffer na WRAM, enviado ao VRAM por DMA) e lista de faixas (etapa 3)
.p816
.smart +
.include "hw.inc"
.import track_info, track_table, title_table
.export ui_clear, draw_track_list, textbuf

TEXT_CELLS = 32 * 28

.segment "ZEROPAGE"
u_i:      .res 2
u_n:      .res 1
u_t:      .res 1
u_cnt:    .res 1
u_total:  .res 1
u_min:    .res 1
u_sec:    .res 1
u_rowoff: .res 2
u_secs:   .res 2
rec:      .res 3                ; ponteiro longo para o registro da faixa
str:      .res 3                ; ponteiro longo para o texto

.segment "BSS"
textbuf:  .res TEXT_CELLS * 2   ; tilemap do BG3: 1 palavra por celula (tile = ASCII - 32, paleta 1)

.segment "RODATA"
s_title:  .asciiz "SNESAMP - TRACK LIST"
s_none:   .asciiz "NO TRACKS IN THIS ROM"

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

draw_track_list:
    jsr ui_clear
    rep #$20
    lda #.loword(s_title)
    sta str
    sep #$20
    lda #^s_title
    sta str+2
    lda #32
    sta u_cnt
    ldx #(1 * 64 + 2)
    jsr put_str
    lda f:track_info+5
    cmp #21
    bcc @n
    lda #20                     ; cabem 20 linhas (a rolagem e da etapa 6)
@n: sta u_total
    lda u_total                 ; sta nao mexe nos flags
    bne @have
    rep #$20
    lda #.loword(s_none)
    sta str
    sep #$20
    lda #^s_none
    sta str+2
    lda #32
    sta u_cnt
    ldx #(3 * 64 + 2)
    jmp put_str
@have:
    rep #$20
    stz u_i
    sep #$20
@row:
    ; rec = track_table + i * 24
    rep #$20
    lda u_i
    asl
    asl
    asl
    sta u_secs                  ; i * 8
    asl
    clc
    adc u_secs                  ; i * 24
    clc
    adc #.loword(track_table)
    sta rec
    ; rowoff = (3 + i) * 64
    lda u_i
    clc
    adc #3
    asl
    asl
    asl
    asl
    asl
    asl
    sta u_rowoff
    sep #$20
    lda #^track_table
    sta rec+2
    ; numero da faixa (coluna 1)
    rep #$20
    lda u_rowoff
    clc
    adc #2
    tax
    sep #$20
    lda u_i
    inc
    jsr put_dec2
    ; titulo = title_table + idx * 32 (coluna 4, 22 caracteres; coluna 26 em branco)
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
    lda u_rowoff
    clc
    adc #8
    tax
    sep #$20
    lda #^title_table
    sta str+2
    lda #22
    sta u_cnt
    jsr put_str
    ; duracao mm:ss (coluna 27)
    ldy #18
    rep #$20
    lda [rec],y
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
    rep #$20
    lda u_rowoff
    clc
    adc #54
    tax
    sep #$20
    lda u_min
    jsr put_dec2
    lda #':'
    jsr put_char
    lda u_sec
    jsr put_dec2
    rep #$20
    inc u_i
    lda u_i
    sep #$20
    cmp u_total
    beq @fim
    jmp @row
@fim:
    rts
