; SNESAMP - etapa 1: prototipo de streaming. Toca um .brr fixo por um anel na ARAM (HiROM 4 MB).
.p816
.smart +
.include "hw.inc"
.import init_ppu, load_text_screen, draw_track_list, track_info, track_table
.include "stream.inc"           ; TRACK_BLOCKS, TRACK_PITCH, TRACK_END_BANK, TRACK_END_LO

DRV_ADDR   = $0300
STREAM_BANK = $C1
TARGET     = 1000               ; folga alvo (blocos); anel = 1600
PREFILL    = 900
MAX_PER_FRAME = 120

.segment "ZEROPAGE"
src:       .res 3               ; ponteiro de 24 bits para o proximo bloco BRR
seq:       .res 1               ; contador de sequencia (7 bits)
wtotal:    .res 2               ; blocos enviados desde o RESTART
rpos:      .res 2               ; blocos consumidos (12 bits), lido do SPC700
flags:     .res 1               ; bit0 = underrun, bit1 = tocando
fill:      .res 2
r_lo:      .res 1
r_hi:      .res 1
r_chk:     .res 1
sent:      .res 1
warm:      .res 1
trk_start: .res 3               ; 1o bloco da faixa (24 bits, endereco CPU)
trk_blocks: .res 3              ; quantidade de blocos
left:      .res 3               ; blocos que faltam para o fim da faixa
trk_pitch: .res 2

.segment "BSS"
mark:      .res 1               ; $5A = chegou ao laco principal
frames:    .res 2
underruns: .res 2
errs:      .res 1               ; timeouts de handshake / checksum de porta
loops:     .res 2               ; voltas da faixa
fill_min:  .res 2
total_sent: .res 2
joy:       .res 2
joy_old:   .res 2
joy_new:   .res 2

.segment "RODATA"
driver:    .incbin "driver.bin"
driver_end:
FINAL_SEQ .set ((driver_end - driver + 1) & $FF)
.if FINAL_SEQ = 0
FINAL_SEQ .set 1
.endif

.segment "CODE"
reset:
    sei
    clc
    xce
    jml @bank
@bank:
    rep #$30
    ldx #$1FFF
    txs
    lda #0
    tcd
    ldx #0
@clr:
    stz $0000,x
    inx
    inx
    cpx #$1000
    bne @clr
    sep #$20
    lda #$00
    pha
    plb                         ; DBR = 0 (registradores); dados da ROM por enderecamento longo
    stz NMITIMEN
    jsr init_ppu
    jsr draw_track_list
    jsr load_text_screen
    jsr init_track
    jsr upload_driver
    rep #$20
    lda #$FFFF
    sta fill_min
    sep #$20
    jsr start_stream
    lda #$5A
    sta mark
    lda #$81
    sta NMITIMEN                ; NMI + leitura automatica do joypad
main:
    wai
    jsr read_joy
    jsr service
    bra main

; joypad 1 (leitura automatica): joy = botoes atuais, joy_new = recem-apertados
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

; ---------------------------------------------------------------- upload do driver pelo IPL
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
    ; executa em DRV_ADDR: contador = ultimo + 2 (nunca 0)
    ldx #DRV_ADDR
    stx APU2
    stz APU1
    lda #FINAL_SEQ
    sta APU0
    sta seq
@rdy: lda APU3
    cmp #$C3
    bne @rdy
    rts

; ---------------------------------------------------------------- pacotes
; wait_echo: A = byte esperado em APU0
wait_echo:
    ldx #0
@w: cmp APU0
    beq @ok
    dex
    bne @w
    inc errs
@ok:
    rts

; send3: manda 3 bytes de [src],y e avanca Y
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

; send_cmd: A = comando, X = argumento de 16 bits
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

; send_block: 1 bloco BRR (9 bytes) de [src]; avanca src (pula o fim do banco) e volta ao inicio no fim da faixa
send_block:
    ldy #0
    jsr send3
    jsr send3
    jsr send3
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
@nb:
    rep #$20
    inc wtotal
    inc total_sent
    sep #$20
    rep #$20
    lda left
    sec
    sbc #1
    sta left
    sep #$20
    lda left+2
    sbc #0                      ; o vai-um do sbc de 16 bits sobrevive ao sep
    sta left+2
    bne @ret
    rep #$20
    lda left
    sep #$20                    ; Z = (left == 0)
    bne @ret
    jsr reset_src               ; fim da faixa: volta ao inicio (emenda sem silencio; a fila de faixas e da etapa 5)
    rep #$20
    inc loops
    sep #$20
@ret:
    rts

; carrega a faixa 0 da tabela do gerador; sem tabela (template), usa a faixa fixa embutida
init_track:
    lda f:track_info+5
    beq @fixed
    ldx #0
@c: lda f:track_table,x
    sta trk_start,x             ; +0..+2 endereco, +3..+5 blocos
    inx
    cpx #6
    bne @c
    rep #$20
    lda f:track_table+6
    sta trk_pitch
    sep #$20
    rts
@fixed:
    lda #STREAM_BANK
    sta trk_start+2
    rep #$20
    stz trk_start
    lda #.loword(TRACK_BLOCKS)
    sta trk_blocks
    lda #TRACK_PITCH
    sta trk_pitch
    sep #$20
    lda #^TRACK_BLOCKS
    sta trk_blocks+2
    rts

reset_src:
    lda trk_start+2
    sta src+2
    lda trk_blocks+2
    sta left+2
    rep #$20
    lda trk_start
    sta src
    lda trk_blocks
    sta left
    sep #$20
    rts

; ---------------------------------------------------------------- fluxo
start_stream:
    jsr reset_src
    lda #1
    ldx trk_pitch
    jsr send_cmd                ; RESTART
    rep #$20
    stz wtotal
    sep #$20
@p: jsr send_block
    rep #$20
    lda wtotal
    cmp #PREFILL
    sep #$20
    bcc @p
    lda #2
    ldx #0
    jsr send_cmd                ; PLAY
    lda #120
    sta warm
    rts

; le rpos/flags do SPC700 (3 portas com checksum; repete se a leitura rasgar)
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
    sta flags                   ; bit0 = underrun, bit1 = tocando
    lda r_hi
    and #$0F
    sta rpos+1
    lda r_lo
    sta rpos
    rts

service:
    stz sent
    jsr read_spc
    lda flags
    and #$01
    beq @ok1
    rep #$20
    inc underruns
    sep #$20
    jmp start_stream            ; volta pelo mesmo caminho do inicio
@ok1:
    rep #$20
    lda wtotal
    sec
    sbc rpos
    and #$0FFF
    sta fill
    sep #$20
    lda warm
    beq @meas
    dec warm
    bra @feed
@meas:
    rep #$20
    lda fill
    cmp fill_min
    bcs @nomin
    sta fill_min
@nomin:
    sep #$20
@feed:
    rep #$20
    lda fill
    cmp #TARGET
    sep #$20
    bcs @done
    lda sent
    cmp #MAX_PER_FRAME
    bcs @done
    inc sent
    jsr send_block
    rep #$20
    inc fill
    sep #$20
    bra @feed
@done:
    rts

nmi:
    rep #$20
    pha
    sep #$20
    lda RDNMI
    rep #$20
    inc frames
    pla
    rti

.segment "HEADER"
    .byte "SNESAMP"
    .res 14, $20
    .byte $21                   ; HiROM, SlowROM
    .byte $00
    .byte $0C                   ; 4 MB
    .byte $00
    .byte $01                   ; NTSC
    .byte $00, $00
    .word $FFFF, $0000
    .res 4, $FF

.segment "VECTORS"
    .word 0, 0, 0, .loword(nmi), 0, 0
    .word 0, 0
    .word 0, 0, 0, .loword(nmi), .loword(reset), 0

.segment "STREAM"
    .incbin "stream.bin"
