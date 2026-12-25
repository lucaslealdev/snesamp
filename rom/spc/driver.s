; SNESAMP - driver SPC700 de streaming (etapa 1). Montar com asar: asar rom/spc/driver.s build/driver.bin
;
; Protocolo (65816 -> SPC700), porta 0 = byte de sequencia, portas 1-3 = dados:
;   byte0 bit7 = 0: pacote de DADOS, 3 bytes de BRR para o anel (3 pacotes = 1 bloco de 9 bytes)
;   byte0 bit7 = 1: pacote de COMANDO: porta1 = comando, porta2/3 = argumento (lo/hi)
;   o byte0 muda a cada pacote (contador de 7 bits); o SPC700 ecoa o byte em $F4 quando terminou.
; Comandos: 1 RESTART(pitch)  2 PLAY  3 STOP  4 PITCH(pitch)  5 VOL(0..127)  6 MARK(pitch): empilha (wtotal, pitch):
;   quando o DSP chega a esse bloco o driver troca o pitch (pitch 0 = para: fim da playlist). Fila de 8, esvaziada pelo RESTART.
;   7 QUERY(n): diagnostico. Responde na hora em $F5/$F6 a palavra da pagina zero em wtotal+n (0 = wtotal, $18 = glitch)
;   e $F7 = $F5 ^ $F6 ^ $A5 (o proximo tique sobrescreve com o relatorio normal, cujo checksum usa $5A).
; SPC700 -> 65816:
;   $F4 = eco, $F5 = rtotal lo, $F6 = (rtotal hi & $0F) | flags<<4, $F7 = $F5 ^ $F6 ^ $5A
;   flags: bit4 = underrun (parou sozinho), bit5 = tocando
;   rtotal = blocos consumidos pelo DSP desde o PLAY (estimado pelo timer 0, exato: pitch/512 blocos por tique)
;   Pronto para receber: $F7 = $C3 (uma vez, antes do 1o tique)
; Console real: o 65816 escreve as portas 1-3 ANTES da porta 0, e o driver so aceita um valor novo da porta 0 depois de
;   duas leituras seguidas iguais (uma leitura simultanea a escrita pode vir errada; no emulador isso nao acontece).
;   Sem isso um valor errado vira um pacote a mais: o anel desalinha de 3 bytes e o DSP toca lixo. Teste: tests/portglitch_test.lua

arch spc700
norom
org $0300
base $0300

!RING      = $0600          ; inicio do anel
!RING_BLK  = 1600           ; blocos no anel (14400 B, ate $3E3F)
!MINFILL   = 8              ; abaixo disso (em blocos) o driver silencia
!DIR       = $0200          ; pagina do DIR = $02

; pagina zero
!last      = $00            ; ultimo byte de sequencia visto
!playing   = $02
!uflag     = $03            ; underrun
!nine      = $04            ; constante 9 (addw nao aceita imediato)
!ringend   = $14            ; constante: endereco logo apos o anel (16 bits)
!ringbase  = $16            ; constante: inicio do anel (16 bits)
!wp        = $06            ; ponteiro de escrita do bloco atual (16 bits)
!wtotal    = $08            ; blocos recebidos desde o RESTART (16 bits)
!rtotal    = $0A            ; blocos consumidos estimados (16 bits)
!acc       = $0C            ; acumulador fracionario do pitch (16 bits)
!pitch     = $0E            ; (16 bits)
!ticks     = $10
!tmp       = $11
!tmp2      = $12
!RING_END  = (!RING+(!RING_BLK*9))
!RING_LAST = (!RING+((!RING_BLK-1)*9))
!qhead     = $19            ; fila de marcadores: indices em bytes (passo 4, 0..$1C)
!qtail     = $1A
!mk        = $1B            ; marcador sendo testado (wtotal 16 bits)
!mkp       = $1D            ; (pitch 16 bits)
!ending    = $1F            ; 1 = o marcador de fim ja foi enfileirado: o fim dos dados nao e subfluxo
!glitch    = $20            ; leituras da porta 0 rejeitadas pela leitura dupla (16 bits; so diagnostico)
!QUEUE     = $0220          ; 8 entradas de 4 bytes: wtotal lo/hi, pitch lo/hi (dentro da pagina do DIR, depois da entrada 0)
!dspaddr   = $F2
!dspdata   = $F3

macro dspw(reg, val)
    mov !dspaddr, #<reg>
    mov !dspdata, #<val>
endmacro

start:
    mov x, #$EF
    mov sp, x
    ; zera a pagina zero do driver
    mov a, #$00
    mov x, #$21
.clr:
    mov $00+x, a
    dec x
    bpl .clr

    %dspw($6C, $60)             ; FLG: mudo, escrita do eco desligada
    %dspw($4C, $00)             ; KON
    %dspw($5C, $FF)             ; KOFF todas
    %dspw($2D, $00)             ; PMON
    %dspw($3D, $00)             ; NON
    %dspw($4D, $00)             ; EON
    %dspw($0D, $00)             ; EFB
    %dspw($2C, $00)             ; EVOL L
    %dspw($3C, $00)             ; EVOL R
    %dspw($7D, $00)             ; EDL
    %dspw($6D, $FF)             ; ESA (nao usado)
    %dspw($0C, $7F)             ; MVOL L
    %dspw($1C, $7F)             ; MVOL R
    ; vozes 1-7 mudas
    mov x, #$10
.vol:
    mov !dspaddr, x
    mov !dspdata, #$00
    inc !dspaddr
    mov !dspdata, #$00
    mov a, x
    clrc
    adc a, #$10
    mov x, a
    cmp x, #$80
    bne .vol
    ; voz 0
    %dspw($00, $7F)             ; VOLL
    %dspw($01, $7F)             ; VOLR
    %dspw($04, $00)             ; SRCN 0
    %dspw($05, $00)             ; ADSR1: desligado -> GAIN
    %dspw($07, $7F)             ; GAIN direto, maximo
    %dspw($5D, (!DIR>>8))         ; DIR
    %dspw($6C, $20)             ; FLG: mudo desligado

    ; DIR[0] = inicio do anel, laco = inicio do anel
    mov a, #(!RING&$FF)
    mov !DIR+0, a
    mov !DIR+2, a
    mov a, #(!RING>>8)
    mov !DIR+1, a
    mov !DIR+3, a

    mov !nine, #9
    mov a, #(!RING_END&$FF)
    mov y, #(!RING_END>>8)
    movw !ringend, ya
    mov a, #(!RING&$FF)
    mov y, #(!RING>>8)
    movw !ringbase, ya
    movw !wp, ya
    mov $FA, #32                ; timer 0: 8 kHz / 32 = 250 Hz
    mov $F1, #$01
.l0:
    mov a, $F4
    cmp a, $F4                  ; leitura dupla (ver main)
    bne .l0
    mov !last, a
    mov a, $FD                  ; zera o contador
    mov $F7, #$C3               ; pronto

main:
    mov a, $FD
    beq .noticks
    jmp tick
.noticks:
    mov a, $F4
    cmp a, !last
    beq main
    cmp a, $F4                  ; console real: a leitura feita no instante em que o 65816 escreve a porta pode vir errada
    bne .glitch                 ; (bits do valor antigo e do novo misturados). So vale se duas leituras seguidas batem.
    mov !last, a
    or a, #0                    ; N = bit 7 (o cmp mexeu nos flags)
    bmi cmd
    ; ---- bloco de dados: 3 pacotes de 3 bytes direto para o anel.
    ; O eco sai logo depois de ler a ultima porta (o 65816 ja pode preparar o proximo pacote).
    mov y, #0
    mov a, $F5
    and a, #$FC                 ; zera END|LOOP do cabecalho (o fim da faixa nao pode parar a voz)
    mov (!wp)+y, a
    inc y
    mov a, $F6
    mov (!wp)+y, a
    inc y
    mov a, $F7
    mov $F4, !last
    mov (!wp)+y, a
    inc y
    call rxpkt
    call rxpkt
    ; fim do bloco: wp += 9; no fim do anel marca END|LOOP no ultimo bloco e volta ao inicio
    movw ya, !wp
    addw ya, !nine
    movw !wp, ya
    cmpw ya, !ringend
    bne .nw
    mov a, !RING_LAST
    or a, #$03
    mov !RING_LAST, a
    movw ya, !ringbase
    movw !wp, ya
.nw:
    incw !wtotal
    jmp main
.glitch:
    incw !glitch
    jmp main

; recebe um pacote de dados (Y = indice no bloco, avanca 3)
rxpkt:
    mov a, $F4
    cmp a, !last
    beq rxpkt
    cmp a, $F4                  ; leitura dupla (ver main)
    bne .glitch
    mov !last, a
    mov a, $F5
    mov (!wp)+y, a
    inc y
    mov a, $F6
    mov (!wp)+y, a
    inc y
    mov a, $F7
    mov $F4, !last
    mov (!wp)+y, a
    inc y
    ret
.glitch:
    incw !glitch
    bra rxpkt

ack:
    mov $F4, !last
    jmp main

; ---- comandos
cmd:
    mov a, $F5
    mov x, $F6
    mov y, $F7
    cmp a, #1
    bne +
    jmp c_restart
+:
    cmp a, #2
    bne +
    jmp c_play
+:
    cmp a, #3
    bne +
    jmp c_stop
+:
    cmp a, #4
    bne +
    jmp c_pitch
+:
    cmp a, #5
    bne +
    jmp c_vol
+:
    cmp a, #6
    bne +
    jmp c_mark
+:
    cmp a, #7
    bne +
    jmp c_query
+:
    jmp ack
c_query:                        ; X = deslocamento a partir de wtotal (enderecamento dp+x: da a volta na pagina zero)
    mov a, !wtotal+x
    mov !tmp, a
    mov $F5, a
    mov a, !wtotal+1+x
    mov $F6, a
    eor a, !tmp
    eor a, #$A5
    mov $F7, a
    jmp ack
c_restart:
    mov !pitch, x
    mov !pitch+1, y
    mov !dspaddr, #$5C
    mov !dspdata, #$01          ; KOFF voz 0
    mov a, #0
    mov !playing, a
    mov !uflag, a
    mov !wtotal, a
    mov !wtotal+1, a
    mov !rtotal, a
    mov !rtotal+1, a
    mov !qhead, a
    mov !qtail, a
    mov !ending, a
    movw ya, !ringbase
    movw !wp, ya
    jmp ack
c_vol:
    mov !dspaddr, #$0C
    mov !dspdata, x
    mov !dspaddr, #$1C
    mov !dspdata, x
    jmp ack
c_mark:
    mov !tmp, x
    mov !tmp2, y
    mov a, x
    or a, !tmp2
    bne .mq
    mov !ending, #1
.mq:
    mov a, !qtail
    mov x, a
    mov a, !wtotal
    mov !QUEUE+0+x, a
    mov a, !wtotal+1
    mov !QUEUE+1+x, a
    mov a, !tmp
    mov !QUEUE+2+x, a
    mov a, !tmp2
    mov !QUEUE+3+x, a
    mov a, x
    clrc
    adc a, #4
    and a, #$1F
    mov !qtail, a
    jmp ack
c_pitch:
    mov !pitch, x
    mov !pitch+1, y
    mov !dspaddr, #$02
    mov !dspdata, x
    mov !dspaddr, #$03
    mov !dspdata, y
    jmp ack
c_play:
    mov a, #0
    mov !rtotal, a
    mov !rtotal+1, a
    mov !acc, a
    mov !acc+1, a
    mov !uflag, a
    mov a, $FD                  ; zera o contador de tiques
    mov !dspaddr, #$02
    mov !dspdata, !pitch
    mov !dspaddr, #$03
    mov !dspdata, !pitch+1
    mov !dspaddr, #$5C
    mov !dspdata, #$00          ; sai do KOFF
    mov !dspaddr, #$4C
    mov !dspdata, #$01          ; KON voz 0
    mov !playing, #1
    jmp ack
c_stop:
    mov !dspaddr, #$5C
    mov !dspdata, #$01
    mov !playing, #0
    mov !uflag, #0
    jmp ack

; ---- tique do timer 0 (A = tiques acumulados, 1..15)
tick:
    mov !ticks, a
    mov a, !playing
    bne .pl
    jmp .report
.pl:
.t1:
    movw ya, !acc
    addw ya, !pitch
    movw !acc, ya               ; A = lo, Y = hi
    mov a, y
    and !acc+1, #$01            ; guarda o bit 8
    lsr a                       ; A = blocos neste tique (acc >> 9)
    clrc
    adc a, !rtotal
    mov !rtotal, a
    bcc .nc
    inc !rtotal+1
.nc:
    dec !ticks
    bne .t1
    ; marcadores de troca de pitch / fim: o DSP ja passou do bloco marcado (rtotal >= wtotal do marcador)?
.mk:
    mov a, !qhead
    cmp a, !qtail
    beq .nomk
    mov x, a
    mov a, !QUEUE+0+x
    mov !mk, a
    mov a, !QUEUE+1+x
    mov !mk+1, a
    movw ya, !rtotal
    subw ya, !mk
    bmi .nomk                   ; rtotal < marcador
    mov a, !QUEUE+2+x
    mov !mkp, a
    mov a, !QUEUE+3+x
    mov !mkp+1, a
    mov a, x
    clrc
    adc a, #4
    and a, #$1F
    mov !qhead, a
    mov a, !mkp
    or a, !mkp+1
    beq .endpl                  ; pitch 0: fim da playlist, para
    mov a, !mkp
    mov !pitch, a
    mov a, !mkp+1
    mov !pitch+1, a
    mov !dspaddr, #$02
    mov !dspdata, !pitch
    mov !dspaddr, #$03
    mov !dspdata, !pitch+1
    bra .mk
.endpl:
    mov !dspaddr, #$5C
    mov !dspdata, #$01
    mov !playing, #0
    jmp .report
.nomk:
    ; folga = wtotal - rtotal (com sinal); < MINFILL -> silencia (nao no fim da playlist: la os dados acabam de proposito)
    mov a, !ending
    beq .chk
    jmp .report
.chk:
    movw ya, !wtotal
    subw ya, !rtotal
    bmi .under                  ; N = bit 15 do resultado (YA)
    cmp y, #0
    bne .report
    cmp a, #!MINFILL
    bcs .report
.under:
    mov !dspaddr, #$5C
    mov !dspdata, #$01
    mov !playing, #0
    mov !uflag, #1
.report:
    ; $F5 = rtotal lo, $F6 = hi&$0F | flags, $F7 = chk
    mov a, !rtotal+1
    and a, #$0F
    mov !tmp, a
    mov a, !uflag
    beq .nu
    or !tmp, #$10
.nu:
    mov a, !playing
    beq .np
    or !tmp, #$20
.np:
    mov a, !rtotal
    eor a, !tmp
    eor a, #$5A
    mov !tmp2, a
    mov $F5, !rtotal
    mov $F6, !tmp
    mov $F7, !tmp2
    jmp main
