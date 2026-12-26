; Comum a player.s e player_msu.s (MSU definido)
; ================================================================ ordem de reproducao
; order[] = faixas nao marcadas "pular" (flags bit 0), embaralhadas por LCG se shuffle
build_order:
    stz ord_n
    lda ntracks
    bne @go
    rts
@go:
    stz bo_i
@i:
.ifndef MSU
    lda bo_i
    jsr set_rec
    ldy #22
    lda [rec],y
    and #$01
    bne @skip
.endif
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
.ifdef MSU
    ldx frames                  ; semente: o instante em que o modo foi ligado
    stx seed
.else
    rep #$20
    lda f:track_info+8          ; semente guardada na ROM: o embaralhamento e reprodutivel
    sta seed
    sep #$20
.endif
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
