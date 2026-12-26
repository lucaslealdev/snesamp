; Comum a player.s e player_msu.s (MSU definido)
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
.ifdef MSU
    jsr mode_changed            ; o firmware repete a faixa sozinho
    lda shuffle
.endif
    cmp t0
    beq @fim                    ; so refaz a ordem se o aleatorio mudou
    jsr build_order
    lda cur_idx
    jsr find_opos
    sta cur_opos
.ifndef MSU
    lda str_idx
    jsr find_opos
    sta opos
.endif
@fim:
    rts
