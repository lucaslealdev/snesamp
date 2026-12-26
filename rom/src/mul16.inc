; Comum a player.s e player_msu.s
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
