# SNESAMP — plano de projeto

Player de música para SNES com gerador de ROM no navegador.
O usuário abre o site, solta um ou mais MP3, escolhe ROM de 4 MB ou 8 MB e baixa um `.sfc` com o player estilo Winamp, que toca as músicas por streaming.

Legenda de confiança, usada no plano inteiro:
- **[GERAL]**: fato de hardware ou formato.
- **[MEDIDO]**: veio de um port real de SNES (referência da skill `snes-musica`).
- **[ESTIMADO]**: conta ou extrapolação, ainda sem medição neste projeto.
- **[A VALIDAR]**: depende de teste no Mesen2 ou no hardware.

Os trechos de código são **esboços curtos** para fixar a ideia. Nenhum está testado, e todo trecho de BRR/SPC700 deve ser conferido contra os scripts de referência da skill.

---

## 0. Visão geral e decisões congeladas

### 0.1 Produto

```
 [ site estático, JS puro, 100% local ]            [ ROM .sfc gerada ]
  MP3 ×N  →  decode → mono → resample → BRR   →    template.sfc + faixas BRR
  tamanho (4/8 MB) → auto-ajuste de taxa            + tabela de faixas + espectro
  títulos (ID3) / espectro (FFT)                    + títulos + checksum
```

### 0.2 Decisões

| # | Decisão | Motivo |
|---|---|---|
| D1 | Áudio **mono**, 1 voz do DSP em streaming (estéreo fica como extra, etapa 11) | Metade da ROM e da CPU. |
| D2 | Taxas definidas por **valor de pitch** do DSP: `0x300, 0x400, 0x580, 0x800, 0xB00, 0x1000` (≈ 6, 8, 11, 16, 22, 32 kHz) | `taxa = pitch × 32000 / 4096`. Reamostrar para a taxa exata evita desvio de tom. |
| D3 | 4 MB = **HiROM** (`$21`). 8 MB = **ExHiROM** (`$25`) | Bancos de 64 KB lineares simplificam o streaming. Os dois mapeamentos compartilham o mesmo código. |
| D4 | Dois templates de ROM, ambos compilados do mesmo fonte: `hirom4.sfc` e `exhirom8.sfc` | A diferença é só o `.cfg` do linker, o cabeçalho e a base de endereços. |
| D5 | Transferência 65816→ARAM por **handshake de 3 bytes** (9 bytes = 1 bloco BRR = 3 apertos) | Simples. O player não tem outro jogo competindo pela CPU. HDMA fica como plano B (etapa 1.7). |
| D6 | Seek e pause usam **keyframes BRR** (bloco filtro 0 a cada ~0,5 s) | BRR depende das amostras anteriores. Sem keyframe, um seek estala. |
| D7 | Gerador: **JS sem dependências**, ES modules, encoder BRR num Web Worker | O site funciona offline e não envia nada a servidor. |
| D8 | Toolchain: **ca65/ld65** (65816), **asar** (SPC700), **Mesen2 sem interface** para testes | Segue as skills `snes-criacao` e `snes-musica`. |
| D9 | Alvo de validação: **emulador** (Mesen2, depois bsnes). Hardware real fica como "não validado" até alguém testar | Regra de honestidade da skill. |
| D10 | **Modo automático: 32 kHz se couber, senão 22 kHz, senão desce (16, 11, 8, 6)** (decidido na etapa 6.7; antes era 16 kHz provisório) | Decisão do usuário depois da medição com a interface completa (6.8): pior quadro 0,80 a 32 kHz, 0,60 a 22 kHz, 0,49 a 16 kHz, sem quadros atrasados nem subfluxo. |

### 0.3 Estrutura de pastas

```
snesamp/
├── PLANO.md
├── rom/
│   ├── src/            main.s ppu.s input.s ui.s player.s stream.s data.inc
│   ├── spc/            driver.s            (asar, arch spc700)
│   ├── cfg/            hirom4.cfg exhirom8.cfg
│   ├── gfx/            skin.png font.png   (gerados por script)
│   └── Makefile        → build/hirom4.sfc, build/exhirom8.sfc, build/manifest.json
├── web/
│   ├── index.html
│   ├── js/             main.js audio.js resample.js brr.js brr.worker.js
│   │                   preemph.js fit.js spectrum.js id3.js rom.js layout.js
│   └── templates/      (gerado: templates em base64 + manifest)
├── tools/              scripts de teste (python/node), runner do Mesen2
└── tests/              fixtures (WAVs sintéticos), testes de unidade do JS
```

---

## Etapa 1 — Núcleo de áudio (protótipo, a parte arriscada)

Meta: uma ROM mínima toca um WAV fixo por streaming a 32 kHz sem falhar. Se isto não funcionar, o resto do projeto não importa. Faça esta etapa antes de qualquer interface.

### 1.1 Referência de BRR (Python)
- Usar `scripts/brr.py enc` e `dsp_model.py check` da skill `snes-musica` como **referência bit-exata**.
- Gerar fixtures: seno 1 kHz, varredura 100 Hz–15 kHz, trecho de música de 30 s (o seu, sem redistribuir).
- Saída: `fixtures/*.brr` + `*.brr.json`.

```bash
S=~/.claude/plugins/cache/snes-skillset/snes-musica/*/skills/snes-musica/scripts
python3 $S/brr.py enc fixtures/sweep.wav fixtures/sweep.brr --rate 32000 --lim 32000
python3 $S/dsp_model.py check fixtures/sweep.brr   # 0 estouros da gaussiana
```

### 1.2 Driver SPC700 mínimo
- Compilar com asar. Inicializar o DSP, apontar `DIR`, tocar **uma voz em laço** com um sample curto residente na ARAM.
- Critério: `dsp_trace.lua` no Mesen2 mostra KON e pitch corretos.

```asm
arch spc700
macro dspw(reg, val)
    mov $F2, #<reg>
    mov $F3, #<val>
endmacro

org $0200
start:
    mov x, #$EF : mov sp, x
    %dspw($6C, $20)        ; FLG: mute off, eco off (bit5 = desliga escrita do eco)
    %dspw($5D, $02)        ; DIR = $0200 (página)
    %dspw($0C, $7F) : %dspw($1C, $7F)   ; volume mestre L/R
    %dspw($00, $7F) : %dspw($01, $7F)   ; voz 0: vol L/R
    %dspw($02, $00) : %dspw($03, $10)   ; pitch $1000 = 32 kHz
    %dspw($04, $00)                     ; SRCN 0
    %dspw($05, $FF) : %dspw($06, $E0)   ; ADSR "sem envelope" (sustain pleno)
    %dspw($4C, $01)                     ; KON voz 0
    bra $
```

### 1.3 Upload do driver pelo IPL (lado 65816)
O SPC700 sai do reset com o IPL ROM esperando o protocolo de upload pelas portas `$2140–$2143`.

```asm
; 65816, A 8 bits, X/Y 16 bits
wait_ipl:  lda $2140 : cmp #$AA : bne wait_ipl
           lda $2141 : cmp #$BB : bne wait_ipl
           ldx #DRIVER_ARAM_ADDR  : stx $2142      ; destino na ARAM
           lda #$01 : sta $2141                    ; != 0 → "vou enviar"
           lda #$CC : sta $2140
wait_cc:   lda $2140 : cmp #$CC : bne wait_cc
           ldy #0 : ldx #0                         ; X = contador de bytes
upload:    lda driver,y : sta $2141
           txa : sta $2140                         ; contador (8 bits)
wait_ack:  cmp $2140 : bne wait_ack
           iny : inx : cpy #DRIVER_SIZE : bne upload
           ; fim: endereço de execução em $2142, $2141=0, contador+2 (nunca 0) em $2140
```

### 1.4 Anel de streaming na ARAM
- Anel de **16 KB** (1820 blocos ≈ 0,9 s a 32 kHz) [ESTIMADO]; tamanho configurável.
- `DIR` aponta para o anel. Todos os blocos têm flags 0, **exceto o último do anel**, que recebe `END|LOOP` (`header |= 0x03`) e laça para o início.
- O 65816 nunca escreve nos blocos à frente da posição de leitura estimada.

```
ARAM: $0000-$01FF  página 0/pilha     $0200-$05FF  driver + DIR
      $0600-$3FFF  anel (≈ 14 KB)     ...  resto livre
```

### 1.5 Estimativa da posição de leitura (lado SPC700)
Com o timer 0 a 250 Hz (`T0 target = 32`, relógio de 8 kHz), cada tique avança `pitch/512` blocos. A 32 kHz isso dá 8 blocos por tique [GERAL; conta confirmada em port real, MEDIDO].

```asm
; timer 0: 8 kHz / 32 = 250 Hz
    mov $FA, #32
    mov $F1, #$01            ; liga timer 0
tick:
    mov a, $FD               ; lê e zera o contador do timer 0
    beq tick_done
    ; read_blk += pitch_hi * 8 (pitch/512 = pitch_hi/2; calibrar)
    ...
tick_done:
    mov $F6, read_blk_lo     ; devolve a posição ao 65816 pela porta 2
```

### 1.6 Transferência por handshake
Protocolo: porta 0 = contador de sequência, portas 1–3 = dados. **3 apertos = 1 bloco BRR de 9 bytes.**

```asm
; 65816: manda 1 bloco (X → ROM, Y → posição no anel)
send_block:
    jsr send3 : jsr send3 : jsr send3 : rts
send3:
    lda $0000,x : sta $2141 : lda $0001,x : sta $2142 : lda $0002,x : sta $2143
    inc seq : lda seq : sta $2140         ; porta 0 muda = "dado novo"
@w: lda $2140 : cmp seq : bne @w          ; SPC700 ecoa o contador
    inx : inx : inx : rts
```

```asm
; SPC700: recebe 3 bytes e grava no anel
rx:   cmp a, $F4 : beq rx                  ; espera mudar a porta 0
      mov a, $F4 : mov last, a
      mov a, $F5 : mov (wp)+, a ...        ; esboço
```

Custos [MEDIDO em outro port, ESTIMADO aqui]: 363 clocks mestres por byte → ~984 B/quadro no máximo. A 32 kHz o player precisa de ~300 B/quadro, ou seja ~0,3 de quadro de CPU. O SPC700 gasta ~20 ciclos por byte → ~35 % do quadro dele.

### 1.7 Plano B: HDMA nas portas
Só se 1.6 não aguentar a 32 kHz com a UI rodando. Ver `orcamento.md` da skill: 4 canais HDMA (p0 = contador por linha). Atenção aos bugs reais: troca de tabela não atômica e receptor sem timeout.

### 1.8 Controle de fluxo e subfluxo (underrun)
- O 65816 mantém `escrita − leitura ≥ 96 blocos` (≈ 48 ms a 32 kHz).
- Diferença negativa = DSP passou da escrita → reposicionar a escrita à frente da leitura. **Nunca interpretar como "cheio"** (bug real, ver `orcamento.md`).
- O driver silencia (volume 0 com rampa curta) se a folga cair abaixo de 8 blocos e avisa o 65816 por uma porta.

### 1.9 Validação sem interface
- Mesen2 headless 60 s: `dsp_trace.lua` captura KON, pitch e escritas no anel.
- Reproduzir o mesmo BRR com `dsp_model.py render` e comparar com a captura (`dsp_trace_diff.py`).
- Rodar nas taxas 8, 16 e 32 kHz. Registrar uso de CPU (`snes-otimizacao`, perfil por quadro).

**Pronto quando:** 60 s a 32 kHz sem subfluxo e sem estalos, captura == simulação, uso de CPU medido e anotado no plano.

---

### 1.10 Resultado da etapa 1 (implementada)

Código: `rom/spc/driver.s` (driver), `rom/src/main.s` (65816), `tools/` (fixtures, empacotador, checksum, anel), `tests/*.lua` (Mesen2 sem interface). `make` gera `build/hirom4.sfc` (HiROM 4 MB, já com cabeçalho e checksum); `make B=build/32k BRR=tests/fixtures/musica30s.brr` usa outra faixa (o padrão do Makefile agora é a faixa de 16 kHz, decisão D10).

**VALIDADO** (Mesen2 sem interface em `~/.local/share/snes-tools/mesen`, NTSC, RAM do 65816 zerada pelo código, ARAM inicial do emulador):

| teste | 8 kHz | 16 kHz | 32 kHz |
|---|---|---|---|
| 60 s, `tests/stream_test.lua`: subfluxos / erros de handshake | 0 / 0 | 0 / 0 | 0 / 0 |
| folga mínima do anel (alvo 1000 de 1600 blocos) | 990 | 980 | 928 |
| deriva da estimativa do timer × posição real do DSP em 60 s (`tests/estimator_test.lua`) | 2 blocos | 4 blocos | 8 blocos (1 tique) |
| CPU do 65816 (`tests/cpu_test.lua`), quadros de 262 linhas | 0,14 | 0,27 | ≈ 0,54 [ESTIMADO, linear] |

- Integridade do anel (`tools/check_ring.py`, dump da ARAM em 2 instantes a 32 kHz): todos os blocos batem com a faixa de origem, em sequência, só o último bloco do anel com END|LOOP.
- A faixa de 30 s dá a volta 2 vezes nos 60 s (emenda sem estalo medida? **não**: só confirmado que o fluxo não para).
- O custo de CPU a 32 kHz não foi medido direto: o laço passa a ocupar ~2 quadros por volta e a medição por linha deixa de valer. A extrapolação dos pontos de 8 e 16 kHz dá ≈ 4,3 linhas por bloco (≈ 270 µs). **Isso é quase o dobro do que o plano esperava (≈ 0,3).** Para 32 kHz a UI da etapa 6 terá menos da metade do quadro. 16 kHz (0,27) cabe com folga.

**Mudanças em relação ao esboço acima** (medidas ou forçadas por bug):
1. **A faixa traz END no último bloco do BRR** (o `brr.py enc` marca). Se passar direto ao anel, a voz para na primeira volta (envelope 0 aos ~30 s). O driver zera `END|LOOP` de todo cabeçalho recebido e põe `END|LOOP` só no último bloco do anel.
2. **Posição de leitura**: 3 portas (`$F5` = lo, `$F6` = hi 4 bits + flags, `$F7` = checksum `lo^hi^$5A`); o 65816 repete a leitura se o checksum falhar. Duas leituras de um contador de 16 bits em portas separadas rasgam.
3. **Contadores de 12 bits** (`wtotal − rpos` mod 4096; ≥ 2048 = o DSP passou da escrita). Sem ambiguidade entre "cheio" e "vazio" (bug 3 de `orcamento.md`).
4. **Recepção do bloco inteiro em sequência** no SPC700 (3 pacotes seguidos, sem tique/comando entre eles), eco logo depois de ler a última porta, contabilidade (ponteiro, contador, volta do anel) uma vez por bloco. A 1ª versão (contabilidade por pacote) fazia ~1800 blocos/s e não sustentava 32 kHz (2000 blocos/s). A versão atual sustenta os 2000.
5. **Comandos** (RESTART com pitch, PLAY, STOP, PITCH) viajam no mesmo canal: bit 7 do byte da porta 0 = comando. Só entre blocos.
6. **Underrun**: o SPC700 solta KOFF e liga a flag se a folga < 8 blocos; o 65816 reinicia pelo mesmo caminho do início (RESTART, pré-carga de 900 blocos, PLAY). O caminho de recuperação funcionou numa falha acidental durante o desenvolvimento, mas **não há teste automático dele**.
7. **Banco**: 7281 blocos por banco (65.529 B); `tools/pack_brr.py` preenche o resto com `$FF`. O 65816 pula o fim do banco quando `lo ≥ $FFF8`. A faixa de 540 KB atravessa 9 bancos e foi tocada inteira.
8. Código no banco `$C0` a partir de `$C08000` (o reset em `$00:FFFC` só vê a metade alta). DBR = 0 para as portas; dados da ROM por endereçamento longo.
9. Handshake de 3 bytes bastou: **o plano B de HDMA (1.7) não foi necessário** para o protótipo, mas a margem de CPU a 32 kHz é pequena (ver acima).

**OUVIDO**: o usuário tocou `digitando.mp3` (3:15, mono, 32 kHz, 3,5 MB) na ROM gerada e confirmou que o áudio saiu bem (emulador; qual não foi informado). Teste de 12000 quadros: 0 subfluxos, folga mínima 928.

**Corrigido depois (9.5)**: a porta 0 passou a ser lida duas vezes pelo driver; com uma leitura só, o primeiro teste em console real falhou.

**NÃO VALIDADO**: comparação amostra a amostra do DSP com `dsp_model.py render` (no lugar dela foram feitas a integridade do anel e a posição do DSP, que cobrem o transporte, não o timbre); `dsp_trace.lua` não foi usado para checar KON/pitch além de `envVolume`; hardware real, bsnes, flashcarts; PAL; 30 min; recuperação de underrun sob teste; emenda do fim da faixa para o início.

## Etapa 2 — Esqueleto da ROM (HiROM 4 MB)

### 2.1 Cabeçalho e vetores
```asm
.segment "HEADER"                      ; arquivo $00FFC0 (HiROM)
    .byte "SNESAMP"                    ; título: 21 bytes, completar com espaços
    .res  14, ' '
    .byte $21                          ; mapeamento: HiROM, SlowROM  ($25 = ExHiROM)
    .byte $00                          ; chipset: ROM simples
    .byte $0C                          ; tamanho: 2^12 KB = 4 MB      ($0D = 8 MB)
    .byte $00                          ; SRAM
    .byte $01                          ; região: NTSC
    .byte $00, $00                     ; desenvolvedor, versão
    .word $FFFF, $0000                 ; complemento, checksum (o gerador recalcula)
.segment "VECTORS"
    .word 0,0, 0,0, 0, nmi, 0, 0       ; nativo: COP BRK ABORT NMI RESET IRQ
    .word 0,0, 0,0, 0, 0, reset, 0     ; emulação: ... RESET em $FFFC
```
(Conferir a ordem exata dos vetores com o manual na skill `snes-dev`.)

### 2.2 Linker config HiROM 4 MB
```
MEMORY { ROM: start=$C00000, size=$400000, fill=yes, fillval=$FF; }   # bancos $C0-$FF
SEGMENTS { CODE: load=ROM; ...  HEADER: load=ROM, start=$C0FFC0; }
```
- Código, fontes e gráficos ficam no **banco `$C0`**. O áudio ocupa os bancos `$C1…`.
- O `Makefile` gera `build/manifest.json` a partir do mapa do ld65 (ver 3.3).

### 2.3 Inicialização
- Desligar NMI e HDMA, forçar blank, limpar VRAM/OAM/CGRAM, `$4200` ligar NMI e leitura automática de joypad.
- Contador de quadros no NMI. Teste automático: a ROM deve chegar ao loop principal e escrever uma marca em WRAM que o Lua do Mesen2 lê.

### 2.4 Checksum (script de pós-build, reutilizado pelo JS na etapa 4.9)
O mesmo algoritmo roda no site. Teste cruzado: o checksum do build (Python) deve ser idêntico ao do JS.

**Pronto quando:** `hirom4.sfc` abre no Mesen2, tela de teste aparece, checksum válido (o Mesen2 não reclama do cabeçalho), CI local roda o teste headless.

---

### 2.5 Resultado da etapa 2 (implementada)

Código: `rom/src/ppu.s` (init do PPU e tela de teste), `rom/src/main.s` (reset, NMI, leitura do joypad), `rom/cfg/hirom4.cfg`, `tools/gen_screen.py` (gera tiles, tilemap e paleta no build), `tools/verify_header.py`, `tests/screen_test.lua`. `make test` roda cabeçalho, 10 s de streaming e a tela.

**VALIDADO** (Mesen2 sem interface, NTSC):
- Cabeçalho: mapeamento `$21`, 4 MB, complemento e checksum conferem com a soma real (`verify_header.py`). O Mesen2 abre a ROM sem aviso no log do teste.
- Inicialização: forced blank, `$2101-$2133` zerados, VRAM (64 KB), CGRAM e OAM limpas, NMI com contador de quadros, joypad por leitura automática. O laço principal alcança a marca `$5A`.
- Tela de teste: 6 pontos de cor (moldura branca, barras verde e laranja, fundo azul) batem com o esperado, e a captura mostra a moldura de 8 px nas bordas.
- Joypad: com A+Start forçados pelo script, `joy = $1080`.
- O streaming continua passando com a tela ligada (`stream_test.lua`, 600 quadros, 0 subfluxos).

**Detalhes que custaram uma volta**:
1. **BG1 do modo 1 é 4 bpp**. Tiles 2 bpp no BG1 aparecem com as cores trocadas. No plano (6.2) o 2 bpp fica no BG2/BG3, como já previsto.
2. Em C0 o código só roda se o reset estiver em `$8000+` do banco (o vetor em `$00:FFFC` espelha a metade alta). O `CODE` começa em `$C08000`.
3. A captura do Mesen tem 239 linhas; a imagem de 224 linhas começa na linha 7.

**NÃO VALIDADO**: PAL; hardware real (RAM/VRAM aleatórias no power-on só foram exercitadas pelo código de limpeza, sem teste dedicado); a checagem cruzada do checksum com o JS (fica para a etapa 4.10). Não há texto na tela ainda (a fonte é da etapa 6).

---

## Etapa 3 — Formato de dados e manifesto

### 3.1 Tabela de faixas (dentro do template, no banco do código)
Um registro de **24 bytes** por faixa (até 99 faixas):

```
+0   u24  brr_addr      endereço CPU do 1º bloco BRR
+3   u24  n_blocks      quantidade de blocos de 9 bytes
+6   u16  pitch         valor do registrador de pitch do DSP
+8   u24  spec_addr     espectro (8 B por quadro de espectro)
+11  u16  spec_frames
+13  u24  loop_block    $FFFFFF = sem laço interno
+16  u16  key_every     blocos entre keyframes (filtro 0)
+18  u16  duration_s
+20  u16  title_idx     índice na tabela de títulos (32 B cada)
+22  u8   flags         bit0 = pular na playlist
+23  u8   reservado
```

### 3.2 Regras de endereçamento
- Nenhum bloco BRR atravessa o fim de um banco de 64 KB → o alocador alinha cada faixa a 9 bytes e **divide faixas grandes em segmentos por banco**, ou deixa o 65816 trocar de banco a cada bloco (decidir na 5.2).
- Endereços sempre em 24 bits CPU. O JS converte *offset no arquivo → endereço CPU* com uma função única (ver 7.3).

### 3.3 `manifest.json` (gerado pelo build do template)
```json
{
 "variant": "hirom4",
 "romSize": 4194304,
 "headerOffset": 65472,
 "codeBankOffset": 0,
 "dataStart": 65536,
 "cpuBase": 12582912,
 "infoBlock": 57328,
 "trackTable": 57344,
 "titleTable": 61440,
 "maxTracks": 99,
 "recordSize": 24,
 "titleSize": 32,
 "blocksPerBank": 7281,
 "blockSize": 9,
 "bankSize": 65536
}
```
O JS não tem endereço fixo escrito à mão: tudo vem do manifesto.

**Pronto quando:** o formato está escrito, um teste lê uma tabela criada por Python e o 65816 a exibe na tela (títulos e durações).

---

### 3.4 Resultado da etapa 3 (implementada)

Código: `rom/src/data.s` (tabelas do template), `rom/src/ui.s` (texto em BG3 e lista de faixas), `tools/make_manifest.py`, `tools/inject_table.py` (**referência em Python do alocador**: o JS da 4.8 deve gerar bytes idênticos), `tools/gen_gfx.py` + `rom/gfx/font8x8_basic.h` (fonte 8×8 de domínio público, D. Hepper/IBM VGA), `tests/tracks_demo.json`. `make demo` gera `build/demo.sfc` com 4 faixas; `make test` roda tudo.

**Formato definido** (os campos de 3.1 ficaram como estavam, com estas adições):
- **Bloco de informações de 16 bytes** em `infoBlock` (= `trackTable − 16`): `"SAMP"`, versão (1), **quantidade de faixas** (u8, offset +5), flags, reservado.
- **Posições** (arquivo = endereço CPU − `$C00000`): `infoBlock 0xDFF0`, `trackTable 0xE000` (99 × 24 B = 0x948), `titleTable 0xF000` (99 × 32 B = 0xC60), cabeçalho `0xFFC0`, dados a partir de `0x10000`. O exemplo antigo de 3.3 punha as duas tabelas sobrepostas (`0xF000` e `0xF800`); corrigido.
- **Regra de banco** (3.2) fechada: um bloco só começa em `lo ≤ 65527`, e as faixas começam em múltiplo de 9 dentro do banco. O leitor pula para o próximo banco quando `lo ≥ $FFF8` depois de um bloco. O alocador em Python e o 65816 usam a mesma regra (a leitura de volta em Python segue esse caminho).
- Título: 32 bytes ASCII terminados em zero (não-ASCII vira `?`; Latin-1 fica para a etapa 6.3). Lista: 20 linhas visíveis, título com 22 caracteres, duração `mm:ss` (até 99:59).
- O manifesto traz também `cpuBase`, `recordSize`, `titleSize`, `blocksPerBank`, `blockSize` e `bankSize`.

**VALIDADO** (Mesen2 sem interface):
- O Python grava a tabela e relê **todos os blocos BRR** de volta pelo caminho do leitor (4 faixas, incluindo uma de 270 KB que atravessa bancos): bytes idênticos aos `.brr`. Checksum e complemento do cabeçalho conferem na ROM gerada.
- O 65816 lê a tabela e desenha 4 linhas (número, título truncado, duração). O teste decodifica o tilemap do BG3 no VRAM e compara cada linha com o texto esperado, gerado pelo Python. Captura de tela conferida.
- ROM sem faixas (template): mostra `NO TRACKS IN THIS ROM`.
- O streaming (faixa fixa do template) continua passando com a UI ligada.

**Bug achado e corrigido**: `sta` não altera flags; o `bne` depois dele tratava "0 faixas" como "há faixas" e travava no laço de minutos. O teste de ROM vazia pegou.

**NÃO VALIDADO**: o JS ainda não existe (a etapa 4.10 compara os bytes com este Python); o 65816 só **exibe** a tabela, e o player ainda toca a faixa fixa do template (a leitura da faixa pela tabela é a etapa 5); ExHiROM (etapa 7); espectro e `key_every` estão reservados e zerados.

---

## Etapa 4 — Gerador de ROM em JS

### 4.1 Interface de upload
- Drag & drop e seletor de arquivos, lista reordenável (arrastar), remoção, seletor **4 MB / 8 MB**, medidor de ROM.
- Validação: extensão e tamanho, `decodeAudioData` falhando → mensagem clara por arquivo.
- Tudo local; uma linha visível: "nenhum arquivo sai do seu computador".

### 4.2 Decodificação e reamostragem
```js
async function decode(file, ctx) {
  const buf = await ctx.decodeAudioData(await file.arrayBuffer());
  return mixToMono(buf);                       // Float32Array
}
async function resample(mono, srcRate, dstRate) {
  const len = Math.ceil(mono.length * dstRate / srcRate);
  const off = new OfflineAudioContext(1, len, dstRate);
  const b = off.createBuffer(1, mono.length, srcRate); b.copyToChannel(mono, 0);
  const s = off.createBufferSource(); s.buffer = b; s.connect(off.destination); s.start();
  return (await off.startRendering()).getChannelData(0);
}
```
- `dstRate = pitch × 32000 / 4096` (ex.: `0x800 → 16000 Hz`).
- Reamostragem com filtro anti-alias razoável. O `OfflineAudioContext` já faz isso. Teste: seno 3 kHz a 8 kHz não aliasa.
- Normalizar pelo pico e, depois, ganho perceptivo (ver 8.3).

### 4.3 Encoder BRR (Web Worker)
Esboço do encoder em malha fechada (4 filtros × 13 shifts por bloco). Operar no domínio de 15 bits, como o hardware:

```js
const PRED = [
  (p1, p2) => 0,
  (p1, p2) => p1 + ((-p1) >> 4),
  (p1, p2) => p1 * 2 + ((-p1 * 3) >> 5) - p2 + (p2 >> 4),
  (p1, p2) => p1 * 2 + ((-p1 * 13) >> 6) - p2 + ((p2 * 3) >> 4),
];
const wrap15 = (s) => (s << 17) >> 17;
const clamp16 = (s) => Math.max(-32768, Math.min(32767, s));

function encodeBlock(x /*16 amostras Int16*/, st /*{p1,p2}*/, forceFilter0) {
  let best = null;
  for (let f = forceFilter0 ? 0 : 0; f < (forceFilter0 ? 1 : 4); f++)
    for (let shift = 0; shift <= 12; shift++) {
      let p1 = st.p1, p2 = st.p2, err = 0; const nib = new Int8Array(16);
      for (let i = 0; i < 16; i++) {
        const pred = PRED[f](p1, p2), tgt = x[i] >> 1;
        let n = Math.round((tgt - pred) / ((1 << shift) / 2));
        n = Math.max(-8, Math.min(7, n));
        const s = wrap15(clamp16(((n << shift) >> 1) + pred));
        err += (s - tgt) ** 2; nib[i] = n; p2 = p1; p1 = s;
      }
      if (!best || err < best.err) best = { err, f, shift, nib, p1, p2 };
    }
  return best;   // header = shift<<4 | f<<2 | loop<<1 | end ; depois 8 bytes de nibbles
}
```
- **Conferir bit a bit contra `brr.py`** (teste na 4.10). Qualquer divergência vira bug aqui, nunca no Python.
- **Keyframes**: `forceFilter0 = (blocoIdx % keyEvery === 0)`. Com `keyEvery = taxa/16/2` (0,5 s).
- **Limite de pico** (`--lim 32000`) e checagem da gaussiana (`dsp_model.py check`) feitos nos fixtures, e a regra de pico replicada no JS.
- O worker processa por faixa e envia progresso (`postMessage({id, pct})`); o worker pool usa `navigator.hardwareConcurrency`.

### 4.4 Pré-ênfase
- FIR curto (≈ 9–15 taps) que compensa a queda da gaussiana, **antes** do BRR, calculado por taxa (menos taxa → mais compensação).
- Coeficientes vêm de `dsp_model.py preemph` e ficam em tabela no JS, por pitch.
- Opção "pré-ênfase: desligada / suave / forte" no site (A/B pelo ouvido, etapa 8).

### 4.5 Orçamento e auto-ajuste de taxa
```js
const PITCHES = [0x300, 0x400, 0x580, 0x800, 0xB00, 0x1000];
const rateOf = (p) => p * 32000 / 4096;
const OVERHEAD = 128 * 1024;                       // código, gráficos, tabelas

function fit(tracks, romBytes, spectrumBytes) {
  const budget = romBytes - OVERHEAD - spectrumBytes;
  for (const p of [...PITCHES].reverse()) {         // da maior para a menor
    const total = tracks.reduce((a, t) => a + Math.ceil(t.sec * rateOf(p) / 16) * 9, 0);
    if (total <= budget) return { pitch: p, total };
  }
  return null;                                       // nem a menor cabe: avisar
}
```
- Modo **automático** (mesma taxa para todas) e **manual por faixa** (o usuário sobe uma faixa e o auto-ajuste rebaixa o resto).
- Medidor ao vivo: `ROM 6,2 / 8 MB`, taxa por faixa, minutos totais. Abaixo de 8 kHz: aviso; abaixo de 6 kHz: "não cabe, remova faixas ou use 8 MB".
- No ExHiROM, o orçamento real é ~7,8 MB (ver 7.2).

### 4.6 Espectro (FFT)
- FFT radix-2 própria (≈ 40 linhas), janela de Hann, 1024 pontos, **30 quadros/s**, 16 barras em escala log de 40 Hz a 16 kHz, 4 bits por barra → **8 bytes por quadro** (240 B/s ≈ 1–5 % da ROM) [ESTIMADO].

```js
function bars16(mag, sr) {                       // mag: Float32Array(N/2)
  const out = new Uint8Array(16), hz = (i) => 40 * Math.pow(16000 / 40, i / 16);
  for (let b = 0; b < 16; b++) {
    const lo = Math.floor(hz(b) / sr * 2 * mag.length),
          hi = Math.max(lo + 1, Math.floor(hz(b + 1) / sr * 2 * mag.length));
    let m = 0; for (let k = lo; k < hi; k++) m = Math.max(m, mag[k]);
    out[b] = Math.max(0, Math.min(15, Math.round((20 * Math.log10(m + 1e-9) + 70) / 70 * 15)));
  }
  return out;
}
const pack = (b) => Array.from({ length: 8 }, (_, i) => (b[2 * i] << 4) | b[2 * i + 1]);
```
- Computar sobre o **áudio já reamostrado e processado** (o que o SNES realmente toca).
- Opção "sem espectro" no site libera ROM. Alternativa sem dados: VU simples pelo `ENVX/OUTX` do DSP (etapa 6).

### 4.7 Metadados (ID3)
- Parser mínimo de ID3v2 (`TIT2`, `TPE1`, `TALB`; UTF-16 e Latin-1). Fallback: nome do arquivo.
- Título editável no site. Limite de 32 caracteres exibidos; conversão para o conjunto de caracteres da fonte (substituir o resto por `?`; ver 6.3).

### 4.8 Montagem da ROM
- Alocador: percorre as faixas, alinha, reserva espectro e títulos, grava a tabela de faixas conforme a 3.1.

```js
function buildRom(tpl /*{bytes, manifest}*/, tracks, size) {
  const rom = new Uint8Array(size).fill(0xFF);
  rom.set(tpl.bytes, 0);
  let cur = tpl.manifest.dataStart;                       // arquivo, nunca CPU
  tracks.forEach((t, i) => {
    cur = skipBankEnd(cur, t.brr.length);                 // não atravessar banco
    rom.set(t.brr, cur);
    writeTrackRecord(rom, tpl.manifest, i, { addr: cpuAddr(cur, size), ...t });
    cur += t.brr.length;
    // espectro e título seguem a mesma regra
  });
  fixChecksum(rom, tpl.manifest.headerOffset);
  return rom;
}
```

### 4.9 Checksum e download
```js
function fixChecksum(rom, h) {
  rom.set([0xFF, 0xFF, 0x00, 0x00], h + 0x1C);        // complemento/checksum provisórios
  let s = 0; for (let i = 0; i < rom.length; i++) s = (s + rom[i]) & 0xFFFF;
  rom[h + 0x1E] = s & 0xFF; rom[h + 0x1F] = s >> 8;
  const c = s ^ 0xFFFF; rom[h + 0x1C] = c & 0xFF; rom[h + 0x1D] = c >> 8;
}
const url = URL.createObjectURL(new Blob([rom], { type: 'application/octet-stream' }));
```
- A ROM é sempre preenchida até 4 ou 8 MB (potência de 2), o que mantém o checksum simples.
- Nome do arquivo: `snesamp.sfc`.

### 4.10 Testes do gerador (Node, sem navegador)
- BRR do JS == BRR do `brr.py` (byte a byte) nos fixtures.
- Alocador: nenhum bloco atravessa banco, tabela consistente, endereços dentro do mapa.
- Checksum JS == checksum Python.
- Auto-ajuste: casos de borda (1 faixa de 20 min em 4 MB, 30 faixas curtas, nada cabe).
- Teste de ponta a ponta: gerar a ROM no Node → rodar no Mesen2 headless → conferir faixa 1 tocando.

**Pronto quando:** a página gera uma ROM de 4 MB com 3 MP3 que o Mesen2 abre e toca (ainda sem a UI bonita), e os testes passam.

---

### 4.11 Resultado da etapa 4 (implementada)

Código em `web/js/`: `brr.js`, `dsp.js` (mono, reamostragem, limitador, checagem da gaussiana), `gauss.js` (tabela exata do DSP), `preemph.js`, `pipeline.js` (uma faixa), `fit.js`, `spectrum.js`, `id3.js`, `rom.js` (alocador, tabela, checksum), `brr.worker.js`, `app.js`, `web/index.html`. Ferramentas: `tools/build_site.mjs` (empacota tudo em `web/dist/site.js`), `tools/make_rom.mjs` (mesmo código, linha de comando), `tools/browser_generate.mjs` e `browser_selftest.mjs` (usam o site de verdade num navegador headless por CDP), `tools/rom_info.py`. `make site` gera o template sem música e o pacote do site; `make test` roda também `node --test tests/js`.

**VALIDADO**:
- **BRR do JS == `brr.py`, byte a byte**, nos 3 fixtures de 32 kHz (seno, varredura que usa os 4 filtros, música de 30 s). 30 s codificam em 1,5 s no Node (o Python leva ~2 min). O encoder não tem antevisão (`--look 1`).
- **ROM do JS == ROM do `inject_table.py`, byte a byte**, com 4 faixas, espectro e títulos com acentos. Releitura dos blocos e do espectro idêntica; nenhum bloco cruza banco; checksum e complemento conferem; ROM cheia e mais de 99 faixas dão erro.
- Reamostragem (SNR > 40 dB em 32→12 kHz; 7 kHz não dobra para 1 kHz ao ir de 44,1 para 8 kHz), limitador, pré-ênfase (ganho DC 1), estouro da gaussiana, FFT e espectro, ID3 v2.3/v2.4 (Latin-1, UTF-16, UTF-8), auto-ajuste (3 min, 15 min, 20 min que não cabem, 30 faixas de 30 s, faixa travada, sem espectro).
- **Ponta a ponta no emulador**: 3 MP3 (com ID3) → `make_rom.mjs` → Mesen2: a lista mostra os 3 títulos e durações, o anel da ARAM contém os blocos da faixa 0 sem diferença e o player toca 30 s sem subfluxo. Depois, o **site de verdade** (Brave headless, `file://`): escolher 3 arquivos (dois MP3 de teste e `digitando.mp3`), a decodificação pelo `decodeAudioData`, o medidor, a geração em workers e o download. A ROM baixada passou nos mesmos testes do Mesen2 (60 s a 22 kHz, 0 subfluxos, folga mínima 972).

**Mudanças em relação ao esboço**:
1. **Reamostragem própria** (sinc com janela de Kaiser, em `dsp.js`) em vez de `OfflineAudioContext`: roda no worker e no Node, dá o mesmo resultado nos dois e é testável. O `decodeAudioData` já devolve o áudio na taxa do contexto do navegador, então há uma reamostragem do navegador antes da nossa quando o arquivo tem outra taxa.
2. **O site é um único script clássico** (`web/dist/site.js`, 218 KB) com o worker embutido como texto (Blob URL): módulos ES e workers por arquivo são bloqueados pelo Chrome em `file://`. O template embutido guarda só os primeiros 128 KB (o resto é `$FF`; o build confere).
3. **O template do site não tem música**. (Na 4.11 original o player tocava a faixa 0 da tabela; a etapa 5 trocou isso pelo player completo e removeu a faixa fixa.)
4. **Pré-ênfase**: o FIR é o mesmo para todas as taxas (a resposta da gaussiana, relativa à taxa da amostra, não depende do pitch); há duas intensidades (4 e 9 dB) de `dsp_model.py preemph_fir`. Nenhuma foi ouvida.
5. **Normalização**: pico em 30000 antes do limitador (opção do site). O loudness por LUFS fica para a etapa 8.3.
6. **D10 aplicado**: na etapa 4 o automático parava em 16 kHz. Depois da medição da 6.8 o teto subiu para 32 kHz (ver D10).
7. **Espectro**: 8 B por quadro, 30 quadros/s, alocado logo depois do BRR de cada faixa (alinhado a 8 B). O player ainda não o lê (etapa 5.5/6). As barras acima do Nyquist da taxa ficam vazias (a 16 kHz, só 8 kHz de banda); revisar na etapa 6.
8. O manifesto ganhou `cpuBase`, `recordSize`, `titleSize`, `blocksPerBank`, `blockSize`, `bankSize`; o JS não tem nenhum endereço escrito à mão.

**NÃO VALIDADO**: nada foi ouvido (as ROMs geradas pelo site só passaram nos testes automáticos; a qualidade com e sem pré-ênfase é decisão da etapa 8); navegadores além do Brave/Chromium headless (Firefox, Safari); ROM de 8 MB (etapa 7); arrastar para reordenar a lista e a edição de título só foram exercitados pela construção do DOM, não por cliques; arquivos que o `decodeAudioData` não abre mostram erro, mas isso não foi testado; tempo de geração de ROMs grandes no navegador (a de 3 faixas, 4 min, levou poucos segundos no headless); a CPU do 65816 a 22 kHz não foi medida (a conta é da 6.7).

---

## Etapa 5 — Player na ROM (lógica)

### 5.1 Máquina de estados
```
STOPPED → LOADING → PLAYING ⇄ PAUSED → (fim) → NEXT / REPEAT / STOPPED
```
Variáveis em WRAM: `cur_track`, `state`, `elapsed_frames`, `vol`, `shuffle`, `repeat`, `seed`.

### 5.2 Motor de streaming contínuo
- Laço principal: enquanto `escrita − leitura < ALVO` → copiar 1 bloco da ROM para a ARAM (usa `send_block` da 1.6).
- Troca de banco da ROM a cada 7280 blocos (`65536/9`); manter ponteiro de 24 bits e `inc` com *wrap* de banco.
- Fim da faixa: escrever um bloco `END` (sem laço) no anel; o SPC700 sinaliza o fim pela porta; o 65816 passa à próxima faixa **sem silêncio** (a próxima faixa continua a escrever no anel atrás da anterior, e o pitch muda no ponto exato).
- Mudança de pitch entre faixas: o 65816 pede ao SPC700 para mudar o pitch ao passar pelo bloco de fronteira (marcador no anel).

### 5.3 Controles
- **Play/Pause:** *pause* = `KOFF`, guardar o bloco atual; *play* = fazer **seek** para esse tempo (um só caminho de código).
- **Seek:** `bloco = round(t × taxa/16)` arredondado para baixo ao **keyframe** anterior, esvaziar o anel, reiniciar o fluxo naquele bloco, `KON`.
- **Volume:** escreve `MVOLL/R` (`$0C/$1C`) em degraus; o volume do usuário não altera o ganho do arquivo.
- **Stop:** `KOFF` + voltar ao bloco 0.

### 5.4 Playlist
- Estrutura: lista de índices na ordem da ROM + ordem de reprodução (embaralhada por LCG com semente fixa gerada no gerador, para ser reprodutível).
- Modos: `repeat off / uma / todas`, `shuffle`.
- Entrada: D-pad ↑/↓ navega, A toca, B pausa/retoma, L/R faixa anterior/próxima, X/Y volume, Start para parar, Select alterna modos.

```asm
; navegar na playlist (X = cursor)
    lda joy_new : bit #JOY_DOWN : beq :+   ; botão recém-pressionado
    inc cursor : lda cursor : cmp track_count : bcc :+
    stz cursor
:
```

### 5.5 Sincronismo do espectro e do relógio
- O relógio vem do **tempo estimado pelo SPC700** (blocos lidos ÷ taxa), não do contador de quadros. Assim pause e seek ficam corretos.
- Índice do espectro = `tempo × 30`; os 8 bytes do quadro vão a uma tabela de alturas em WRAM e depois a sprites/tiles no V-blank.

### 5.6 Casos de borda
- Playlist vazia, faixa de 1 s, última faixa com *repeat off* (para e mostra "STOP").
- Seek além do fim, pause durante a troca de faixa, volume 0.

**Pronto quando:** tocar a playlist inteira com *next*, *prev*, *seek* e *pause* em um teste headless (script de joypad do Mesen2) sem estalo e sem desvio de tempo > 1 s em 10 min.

---

### 5.7 Resultado da etapa 5 (implementada)

Código: `rom/src/player.s` (fluxo, playlist, controles, relógio, espectro), `rom/src/ui.s` (texto do player), `rom/spc/driver.s` (comandos novos), `tools/shuffle_ref.py` (referência do embaralhamento). Testes (Mesen2 sem interface): `tests/player_test.lua`, `edge_test.lua`, `underrun_test.lua`, `long_test.lua`, `smoke_test.lua`. `make test` roda tudo menos o longo (`make test-long`, 10 min de emulação).

**Controles** (joypad 1): D-pad ↑/↓ cursor, **A** toca a faixa do cursor, **B** pausa/retoma (parado: toca o cursor), **L/R** anterior/próxima (na ordem da playlist, dá a volta), **X/Y** volume (16 níveis), **←/→** seek de ∓10 s, **Start** para, **Select** cicla o modo: `OFF → ONE → ALL → SHUF → SH+ALL`. A ROM não toca sozinha ao ligar.

**Como funciona**:
- **Troca de faixa sem silêncio**: quando o fluxo chega ao fim de uma faixa, o 65816 escolhe a próxima (repeat/shuffle), continua a escrever no mesmo anel e manda ao SPC700 um marcador `MARK(pitch)` com a posição de escrita. O driver troca o pitch quando o DSP chega a esse bloco (granularidade de um tique, 4 ms). O 65816 guarda uma fila de 8 fronteiras para o relógio e a tela mudarem de faixa no mesmo instante. Fim da playlist = marcador com pitch 0 (o driver para e ignora o "subfluxo" dos últimos blocos).
- **Relógio**: contado em blocos consumidos (estimativa do timer do SPC700, estendida para 24 bits no 65816), em meios-blocos por segundo = `pitch/128*125`. Sem divisão no laço do quadro. Seek, pausa e retomada recalculam o tempo a partir do bloco.
- **Seek/retomada** usam keyframes: `key_every` é potência de 2 (a maior ≤ 0,5 s: 128, 128, 256, 256, 512, 512 blocos para 6, 8, 11, 16, 22, 32 kHz), então o alinhamento é uma máscara AND. O endereço de um bloco qualquer sai de `lo/9 = (lo × 7282) >> 16` mais subtrações de 7281 blocos por banco.
- **Pausa** = `STOP` (KOFF) e guarda o keyframe anterior; **retomar** = `RESTART` + pré-carga de 250 blocos + `PLAY` (o mesmo caminho do seek). Ao recomeçar há ~0,1 s de silêncio (a pré-carga); isso é aceito para ações do usuário, e a troca automática de faixa não tem silêncio.
- **Espectro** (5.5): o quadro `tempo × 30` da faixa atual vai para `spec_bars` (8 bytes) a cada quadro de vídeo; a tela da etapa 6 vai desenhá-lo.
- Embaralhamento: Fisher-Yates com LCG de 16 bits (`seed·25173 + 13849`, byte alto com rejeição) a partir da semente do bloco de informações (`0xACE1`); a faixa atual vai para o início. Faixas com `flags` bit 0 ficam fora da ordem.
- O template não tem mais faixa embutida: sem faixas na tabela mostra `NO TRACKS IN THIS ROM`.

**VALIDADO** (Mesen2 sem interface, NTSC):
- `player_test` (3 faixas a 16, 8 e 32 kHz): ligar sem tocar; A, cursor, pausa (DSP mudo, relógio parado), retomada perto da posição pausada, seek ±10 s, volume (MVOL no DSP), R/L (pitch do DSP troca para o da faixa), Start, **fim da playlist** com troca automática 8 kHz → 32 kHz (pitch trocado no limite), Select nos 5 modos, repeat all voltando à faixa 0, **aleatório igual à referência em Python** (duas faixas atuais diferentes) e R seguindo a ordem. Nenhum quadro com o DSP mudo durante PLAY fora do ~0,4 s depois de um comando do usuário.
- `edge_test` (faixas de 0,3 s): repeat all com várias fronteiras pendentes na fila, a faixa marcada "pular" nunca toca, ~3000 quadros de botões aleatórios (semente fixa) sem estado inválido nem erro de handshake, Start + A funcionam depois, volume 0 zera o MVOL.
- `underrun_test`: o driver é enganado (`rtotal += 1700`); o player vê o subfluxo, recomeça do keyframe e mantém a posição.
- `long_test`, **10 min** (36000 quadros, 59 trocas de faixa): 0 subfluxos, 0 erros, erro do relógio em cada troca ≤ 1 s, tempo do player 598 s contra 597,3 s emulados (+0,7 s). A diferença é do relógio de áudio do emulador (32040 Hz, +0,125 %), não do player: ele conta blocos do DSP.
- ROM gerada pelo site no Brave (3 arquivos, 16 kHz por padrão) toca no Mesen2 (`smoke_test`).

**Bugs achados pelos testes** (todos corrigidos): `sec` é instrução do 65816 (a variável virou `elapsed`); contador de linhas da lista colidia com o dígito da dezena; `sta` não altera flags (três vezes); no fim da playlist o driver tratava os últimos 8 blocos como subfluxo e o player recomeçava a faixa (agora o marcador de fim desliga essa checagem).

**NÃO VALIDADO**: audição (a comparação de som do seek/pausa não foi ouvida: um clique ao recomeçar de um keyframe seria possível); hardware real e flashcarts; a duração do `service` por quadro e a CPU livre para a interface (etapa 6.7, agora com o player real rodando para medir); `Select+Start` e outros combos não existem; seek além do fim só foi testado pelo clampe em `player_test`/`edge_test` indiretamente; faixas > 36 min (o índice do espectro é de 16 bits).

---

## Etapa 6 — Visual Winamp

### 6.1 Layout (tela 256×224, Modo 1)
```
┌──────────────────────────────────────────┐
│ ▓ SNESAMP ▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓ _ □ x │  barra de título (gradiente por HDMA)
├──────────────┬───────────────────────────┤
│ 02:31        │ ▁▃▅▇█▇▅▃▂▁▂▄▆█▆▃▂         │  tempo + 16 barras de espectro
│ ♪ Artista - Título (rolando)  16 kHz     │  marquee + taxa
│ ═══════●══════════   [vol ▮▮▮▯▯]         │  seek + volume
│ ⏮  ▶  ⏸  ⏹  ⏭      [SHUF] [REP]         │  botões
├──────────────────────────────────────────┤
│ 1. Faixa um              03:12           │
│►2. Faixa dois            04:01           │  playlist (8 linhas, rolagem)
│ 3. Faixa três            02:58           │
└──────────────────────────────────────────┘
```

### 6.2 Camadas
- **BG1** (4 bpp): moldura/skin estáticos. **BG2** (2 bpp): fundo/telas. **BG3** (2 bpp): textos.
- **Sprites:** barras do espectro (16 colunas), cursor da playlist, botões pressionados.
- Paleta estilo Winamp clássico (cinza metálico, verde `#00FF00` no espectro, laranja no tempo).

### 6.3 Fonte e texto
- Fonte 8×8 com ASCII e Latin-1 útil (á é í ó ú ã õ ç), gerada por script a partir de uma fonte livre.
- Conjunto fixo: o gerador JS converte `string → Uint8Array` na codificação da fonte. Caracteres fora do conjunto viram `?`.
- Marquee: rolagem de 1 px por quadro do BG3 (`BG3HOFS`) para títulos longos.

### 6.4 Orçamento de V-blank
- Todas as atualizações de VRAM por **DMA no NMI**, em lote:
  - espectro (16 sprites/OAM, 128 B de OAM no máximo),
  - relógio (4 tiles),
  - cursor/playlist só quando muda.
- Se estourar o V-blank, mover parte da cópia para o próximo quadro. Medir com a skill `snes-otimizacao` (escritas fora do V-blank).

### 6.5 Efeitos opcionais
- HDMA no gradiente da barra de título e no fundo.
- Animação de botão ao pressionar. Opção de mouse SNES (porta 1) como extra.

### 6.6 Geração dos gráficos
- Script único (Python ou Node) converte `skin.png` e `font.png` em tiles 2/4 bpp + tilemaps + paleta, produzindo `.inc` para o ca65. Build reprodutível.

### 6.7 Revisão da taxa padrão (D10)
- Com a UI completa, medir com `tests/cpu_test.lua` o custo por quadro em 16 kHz e em 32 kHz (e 22 kHz), no pior caso de tela (rolagem de título, espectro, redesenho da playlist).
- A medição de 32 kHz precisa de método melhor que o da etapa 1, onde o laço passa de 1 quadro e a contagem por linha deixa de valer (por exemplo, contar quadros atrasados e blocos enviados por quadro).
- Se sobrar folga, subir o padrão e registrar o número medido aqui.

**Pronto quando:** capturas de tela do Mesen2 headless mostram a UI completa tocando música, sem tearing, texto legível, espectro em sincronia.

---

### 6.8 Resultado da etapa 6 (implementada)

Código: `tools/gen_gfx.py` (gera moldura, tiles, paletas e tabelas no build; também `build/skin_preview.png`), `rom/src/ui.s` (interface inteira), `rom/src/ppu.s` (carga e envio por DMA no V-blank). Testes: `tests/ui_test.lua` (estados visuais, letreiro e auditoria do PPU), `tests/cpu_test.lua`, `tests/full_test.lua`, `make test-perf`.

**Layout final** (256×224, modo 1, BG3 na frente):
- BG2 (4 bpp), estático: moldura metálica com chanfros, barra de título em degradê de 14 tons (paleta própria; o HDMA foi descartado, ver abaixo), painel do display, canaleta da busca, base dos botões, canaleta do volume e painel da playlist. São 35 tiles sem repetição.
- BG1 (4 bpp), dinâmico: ícone de estado (▶/❚❚/■), **espectro de 16 barras × 7 tiles** com cor por linha (verde, amarelo, laranja, vermelho) e queda suave de 3 px por atualização, barra de busca preenchida até o marcador, volume em 8 tiles e 5 botões de transporte 16×16. O botão apertado fica realçado por 8 quadros, com a paleta de chanfro invertido.
- BG3 (2 bpp, com prioridade): tempo em laranja, duração, taxa, `TRK nn/nn`, modo, título (28 colunas; letreiro de 1 caractere a cada 12 quadros quando é mais longo), `VOL nn` e a playlist com 10 linhas e rolagem que segue o cursor.
- Sprite 0: marcador da barra de busca.
- O envio ao VRAM é só do que mudou (bits de `ui_dirty`): texto (1792 B), linhas 3 a 15 do BG1 (832 B) e OAM. Tudo por DMA logo depois do WAI. A auditoria de PPU (`ppu_audit.lua` da skill `snes-criacao`) não acusou nenhuma escrita fora da janela; a última termina na linha 241.

**Revisão de D10 (6.7), medida com a interface completa** (Mesen2, faixa `digitando.mp3`, 1050 quadros, linha em que o laço volta ao WAI):

| taxa | média | p90 | pior quadro | quadros atrasados | subfluxos | folga mínima |
|---|---|---|---|---|---|---|
| 16 kHz | 0,37 | 0,40 | 0,49 | 0 | 0 | 980 |
| 22 kHz | 0,47 | 0,51 | 0,60 | 0 | 0 | 972 |
| 32 kHz | 0,63 | 0,69 | 0,80 | 0 | 0 | 834 |

32 kHz com a faixa inteira (3:15, 11.712 quadros tocando): 0 subfluxos, 0 quadros atrasados, o relógio chega a 195 de 196 s e o player para no fim. **A extrapolação da etapa 1 (0,54 só de streaming) estava pessimista**, e 32 kHz cabe com a interface. A folga no pior quadro é de 20 %.

O que tornou isso possível (a primeira versão da interface atrasava metade dos quadros a 16 kHz e dava subfluxo a 32 kHz):
1. **FastROM** (`$FFD5 = $31`, `MEMSEL = 1`): código e dados a 3,58 MHz. Isso muda o cabeçalho para HiROM+FastROM; flashcarts e emuladores comuns aceitam [A VALIDAR em hardware].
2. **Espectro por tabela**: `bar_col[h]` traz as 7 palavras de tilemap de cada altura (57 × 14 B), e cada coluna é uma cópia de 7 palavras. Antes eram ~120 linhas, agora ~2.
3. **Envio de bloco sem sub-rotinas** (macro `HS3` com espera e limite inline).
4. **Display incremental**: quando só o segundo muda, redesenha uma linha.

O custo restante é quase todo do **handshake com o SPC700**, cerca de 3,6 linhas por bloco (o SPC700 é o gargalo: ~60 ciclos dele por aperto). Para subir a folga ou abrir espaço para estéreo, o próximo passo é o plano B de HDMA (1.7).

**Decisão D10 (usuário, depois da medição)**: o automático tenta 32 kHz; se não couber, 22 kHz; se nem isso couber, desce pelas taxas menores. `AUTO_MAX_PITCH = $1000` em `web/js/fit.js`.

**Mudanças em relação ao esboço**: o **gradiente por HDMA na barra de título foi descartado**. Escrever CGRAM por HDMA a cada linha deixava a cor 0 errada na tela inteira (o CGADD volta a apontar para outra entrada entre as escritas). O degradê virou 14 cores fixas da paleta 1. A fonte continua a font8x8 só ASCII; os acentos de 6.3 ficam para quando o gerador converter Latin-1. O mouse e a animação dos botões ao segurar ficaram de fora.

**NÃO VALIDADO**: hardware real (FastROM, tempos de DMA, ARAM e RAM aleatórias); nada foi ouvido nem visto num televisor; a fonte em negrito da font8x8 pode ficar pesada em CRT; a acessibilidade de cores (verde e laranja) não foi revisada.

---

### 6.9 Tema estilo Winamp 2 (pedido do usuário depois da etapa 8)

Arte própria, inspirada no Winamp 2 clássico (não copia os bitmaps de skin de Winamp ou AIMP, que têm direitos):
- **Janelas**: corpo cinza-azulado com chanfros; barras de título escuras com **frisos dourados** dos dois lados do nome (`SNESAMP` e `PLAYLIST`). Display e playlist em **preto**, como o LCD do Winamp.
- **Tempo em dígitos grandes de 7 segmentos verdes** (BG1, 8×16), com o ícone de estado ao lado. Abaixo, em verde: `/mm:ss NNkHz` e `faixa/total MODO`. Embaixo, o título rolando.
- **Espectro** verde → amarelo → laranja → vermelho. **Barra de busca** só com a canaleta e o **marcador dourado** (sprites 0 e 1). **Volume** com o preenchimento verde, amarelo e vermelho por posição.
- **Botões** cinza-claros com ícones escuros (anterior, play, pausa, stop, próxima); apertado = face mais escura e chanfro invertido.
- **Playlist** (8 linhas visíveis, com uma barra de título de 16 px e 4 px de folga em volta do texto `PLAYLIST`): `nn. título  mm:ss` em verde, a faixa que toca em branco e o **cursor como barra azul** (28 sprites atrás do texto). Os marcadores `>` e `*` saíram.
- **Fontes** (BG3, 192 caracteres: ASCII e **Latin-1**, então acentos agora aparecem em vez de `?`): **fina**, renderizada da *Pixel Operator Mono 8* (CC0, Jayvee Enaguas; `rom/gfx/fonts/`), que é o padrão; e **grossa**, a font8x8 de domínio público. O site tem a opção "Fonte". A fonte grossa é gravada por cima da fina em `manifest.fontOffset` (3072 B).
- O título "SNESAMP" saiu da linha 0, que cai no overscan.

**Medido**: CPU a 32 kHz com o tema novo: média 0,63, pior quadro 0,77, 0 atrasados, 0 subfluxos. `make test` inteiro passa, incluindo um título com acentos na tela de teste e a fonte grossa conferida byte a byte numa ROM gerada pelo site.
**NÃO VALIDADO**: comparação lado a lado com o Winamp feita pelo usuário; legibilidade da fonte fina num televisor.

---

### 6.10 Letreiros (pedido do usuário)

- **Faixa que toca** (linha 10, 28 colunas): rola **sempre**, em círculo, como no Winamp: `título  ***  título  ***`. Anda 1 caractere a cada 10 quadros (6 por segundo) e espera 1 s quando a faixa muda.
- **Playlist**: só o **item em foco** (cursor) rola, e só se o título passar das 17 colunas. Também espera 1 s antes de começar. Quando o foco sai, a lista é redesenhada e o item volta ao começo do título.
- Rotina única `mq_draw` (texto virtual = título + separador, janela de N colunas, deslocamento).
- Bug achado pelo teste: `TAY` com índice de 16 bits copia também o byte alto do acumulador, e os caracteres saíam como lixo. Corrigido zerando o byte alto antes.
- Teste: `tests/marquee_test.lua`. O título curto rola (8 versões em 4,5 s), o item longo em foco rola (34 versões), os itens fora de foco ficam parados, o item volta ao começo quando perde o foco e o item curto em foco não rola. A CPU a 32 kHz ficou em média 0,64 e pior quadro 0,82, com 0 atrasados e 0 subfluxos.

---

## Etapa 7 — ExHiROM 8 MB

### 7.1 Cabeçalho
- `$FFD5 = $25` (ExHiROM; `$35` seria com FastROM), `$FFD7 = $0D` (2^13 KB = 8 MB).
- No arquivo, **o cabeçalho de uma ROM ExHiROM fica em `0x40FFC0`** (a segunda metade é mapeada em `$40-$7D`; o `$00:FFC0` espelha `$40:FFC0`) [A VALIDAR no Mesen2].

### 7.2 Mapa de endereços
| Região do arquivo | Endereço CPU | Observação |
|---|---|---|
| `0x000000–0x3FFFFF` | `$C0:0000–$FF:FFFF` | primeiros 4 MB |
| `0x400000–0x7DFFFF` | `$40:0000–$7D:FFFF` | segundos 4 MB (até o banco `$7D`) |
| `0x7E0000–0x7FFFFF` | **inacessível linear** (`$7E`/`$7F` = WRAM) | não usar para dados |

→ **Orçamento utilizável ≈ 7,875 MB**, não 8. O medidor do site usa esse valor [GERAL, A VALIDAR].

```js
function cpuAddr(off, size) {
  if (size === 0x400000) return 0xC00000 + off;            // HiROM 4 MB
  return off < 0x400000 ? 0xC00000 + off : off;            // ExHiROM
}
function usableEnd(size) { return size === 0x400000 ? size : 0x7E0000; }
```

### 7.3 Template ExHiROM
- `cfg/exhirom8.cfg`: o **código, o cabeçalho e os vetores ficam no banco `$40`** (arquivo `0x400000`), por causa do vetor de reset em `$00:FFFC` (espelho de `$40:FFFC`).
- Dados de áudio começam em `$C1` e seguem; ao fim de `$FF`, continuam em `$41…$7D`.
- O manifesto traz `headerOffset: 0x40FFC0`, `codeBankOffset: 0x400000`.

### 7.4 Mudanças no player
- O ponteiro de 24 bits precisa **saltar de `$FF:FFFF` para `$41:0000`** ao ler uma faixa longa. Tratar no `inc` do ponteiro de ROM (5.2) com uma tabela de "próximo banco".
- Um teste especial: faixa que atravessa o fim de `$FF`.

### 7.5 Compatibilidade
- Emuladores (Mesen2, bsnes): suportam [A VALIDAR neste projeto].
- Flashcarts: **varia**. O site mostra: *"8 MB: ExHiROM — emulador e flashcarts com suporte a ExHiROM"*.
- Opção no site para "4 MB (compatível com tudo)" sempre visível.

### 7.6 Testes
- ROM de 8 MB com 3 faixas (uma delas atravessando `$FF→$41`): toca inteira, checksum válido, Mesen2 detecta como ExHiROM.
- Seek para uma posição depois da fronteira.

**Pronto quando:** 8 MB passa nos mesmos testes de 4 MB, mais o teste de fronteira.

---

### 7.7 Resultado da etapa 7 (implementada)

Código: `rom/cfg/exhirom8.cfg`, `rom/src/hdr_exhirom8.s` (cabeçalho, vetores e trampolins no banco `$40`), `rom/src/hdr_hirom4.s` (o cabeçalho de 4 MB saiu do `main.s`). Também `web/js/rom.js` e `tools/inject_table.py` (regiões de dados), `web/js/fit.js` (orçamento por região), `tools/build_site.mjs` (dois templates) e `tests/exhirom_test.lua`. `make` gera `build/exhirom8.sfc` e `build/manifest8.json`, `make test-ex8` roda o teste do emulador, `node tools/make_rom.mjs … --size 8` gera pela linha de comando, e o site tem a opção "8 MB ExHiROM".

**Como ficou** (o mesmo objeto do 65816 serve às duas variantes; só o cabeçalho e o `.cfg` mudam):
- O código, as tabelas e a fonte continuam no **banco `$C0`** (arquivo `0x000000`, FastROM). O cabeçalho (`$35`, `$0D`) fica no arquivo `0x40FFC0` com os vetores, e o banco `$00:8000-FFFF` espelha o `$40`. O reset e o NMI apontam para **trampolins** `jml` em `$00:FF80` que saltam para o código em `$C0`. Assim o 7.3 do esboço (código no banco `$40`) não foi necessário, e o código roda a 3,58 MHz como no 4 MB (os bancos `$40-$7D` são sempre lentos).
- **Regiões de dados** no manifesto: `[0x10000, 0x400000)` = `$C1-$FF` e `[0x410000, 0x7E0000)` = `$41-$7D`. O banco `$40` fica reservado e `$7E/$7F` são WRAM. Orçamento: **7,75 MB** de dados, menos o maior espectro de uma faixa (o espectro não pode atravessar a fronteira e é empurrado para `$41`).
- Endereço da CPU: `off < 0x400000 → $C00000 + off`, senão `= off`.
- 65816: no `inc` do banco do ponteiro de leitura, `$FF + 1 = $00` vira `$41`. No seek (`set_src`), banco ≥ `$100` vira `banco − $BF`. O espectro é lido com aritmética linear e por isso não atravessa a fronteira (garantido pelo alocador).
- O cabeçalho em `0xFFC0` fica todo `$FF` na ROM de 8 MB, para o emulador não confundir com HiROM.

**VALIDADO** (Mesen2 sem interface):
- O template de 8 MB liga pelo trampolim e mostra `NO TRACKS IN THIS ROM`. O cabeçalho confere (`$35`, 8 MB, checksum = soma real).
- ROM de 8 MB com 3 faixas (digitando 32 kHz, 30 s a 32 kHz e 30 s a 16 kHz começando em `$FF:D458`): a faixa 3 **toca atravessando `$FF → $41`** (o ponteiro passou pelos dois bancos e nunca leu `$40` nem `$00`). O anel da ARAM confere com os blocos da faixa depois da fronteira (`check_ring.py`). **Seek de +10 s para depois da fronteira** cai no banco `$42` certo e o anel confere. O espectro lido de `$44:F328` bate com a ROM. 0 subfluxos e 0 erros.
- **JS == Python, byte a byte**, numa ROM de 8 MB com 4,3 MB de blocos (uma faixa atravessa a fronteira, um espectro é empurrado). O banco `$40` fica intacto, exceto complemento e checksum. A leitura de volta é idêntica e ROM cheia dá erro.
- Site (Brave headless): opção 8 MB, 3 arquivos (3,9 min) a 32 kHz (não caberiam em 4 MB a 32 kHz), download `snesamp-8mb.sfc`. A ROM tocou no Mesen2 (`smoke_test`).

**NÃO VALIDADO**: bsnes e outros emuladores; **flashcarts** (o site avisa "flashcarts variam"); hardware; faixas de mais de 36 min (o índice do espectro é de 16 bits e o maior espectro descontado do orçamento cresce com a faixa).

---

## Etapa 8 — Qualidade de áudio (decidida pelo ouvido)

### 8.1 Validadores automáticos (triagem, não veredito)
- `validar_brr.py` e `dsp_model.py check` em **todas** as faixas dos fixtures (0 estouros da gaussiana, pico limitado, laço alinhado).
- No JS: limite de pico antes do BRR e *soft limiter* de antevisão.

### 8.2 Página A/B
- Gerar com `escolha_ab.py` uma página com: original, 8 kHz, 11 kHz, 16 kHz, 32 kHz, com e sem pré-ênfase.
- O usuário ouve e decide: **taxas padrão, intensidade da pré-ênfase, faixa mínima aceitável**. Registrar a decisão no plano.

### 8.3 Volume
- Alvo: igualdade medida + ~3 dB perceptivos (`loudness.py ganho --percepcao 3`), sem clipe duro.
- Com faixas de volumes diferentes, **normalizar por LUFS** entre elas (opção no site).

### 8.4 Laço e fim de faixa
- Faixas sem fade: padding de zeros no fim, pequeno *fade-out* opcional (50 ms) para evitar estalo.

**Pronto quando:** o usuário aprovou os padrões de taxa e pré-ênfase depois de ouvir.

---

### 8.5 Andamento da etapa 8

**Rodada 1 de A/B** (`build/ab/escolha.html`, digitando 0:40-1:05, volumes igualados ao original, modo cego desligado). Escolhas do usuário:
- Taxas: em todos os pares ganhou a taxa maior (32 > 22 > 16 > 11 > 8 > 6). Nenhuma observação sobre o que é aceitável: **o piso continua indefinido**.
- Pré-ênfase: 16 kHz desligada > suave, mas forte > desligada; 8 kHz suave > desligada e forte > desligada; 32 kHz suave > desligada. 22 kHz não foi testado.

**Aplicado a partir dela** (decisões provisórias, a rodada 2 confirma):
- Pré-ênfase **"automática"**, que vira o novo padrão do site: forte até 16 kHz, suave acima (`autoPreemph` em `web/js/pipeline.js`). As opções manuais continuam.
- **Normalização por LUFS** (8.3), porque a por pico deixava as versões com pré-ênfase até 3,4 dB mais baixas. Todas as faixas vão a **-14 LUFS**, com +3 dB até 8 kHz e +1,5 dB a 11 kHz pela regra de percepção da skill [ESTIMADO, não ouvido] e ganho máximo de +24 dB. O limitador segura os picos. O LUFS do JS bate com o `loudness.py` (±0,01). Teste: duas faixas com 18 dB de diferença saem a 0,5 LU uma da outra. "Por pico" continua no `make_rom.mjs --normalize peak`.

**Rodada 2** (`build/ab2/escolha.html`, digitando 1:40-2:05, gerada pelo pipeline novo). Escolhas: 16 kHz forte > suave; 8 kHz suave = forte; 22 kHz suave > desligada e suave = forte; 32 kHz suave = forte; 11 kHz > 6 kHz; 11 kHz = 8 kHz. Nenhuma observação escrita.

**Decisões finais da etapa 8** (o relatório decidiu; nos empates fica a escolha anterior):
- **Pré-ênfase automática** (padrão do site): **forte até 16 kHz, suave em 22 e 32 kHz**. A suave ganhou da desligada a 22 e a 32 kHz, e a forte empatou nas duas.
- **Piso do automático: 8 kHz** (`AUTO_MIN_PITCH`): 8 kHz empatou com 11 kHz e 6 kHz perdeu. Se nem 8 kHz couber, o site diz que não cabe e sugere 8 MB ou remover faixas. 6 kHz continua disponível só escolhendo a taxa na faixa, com o aviso de som abafado. Esta é a minha leitura do "6 kHz perdeu", já que não houve observação; a mudança é de uma linha se o usuário quiser 6 kHz de volta no automático.
- **Taxas do automático**: 32 → 22 → 16 → 11 → 8 kHz (D10 + piso).
- **Sobra de espaço** (pedido do usuário): depois de achar a maior taxa comum que cabe, o espaço que sobra sobe **um degrau** no **maior número possível de faixas**, das mais curtas (as mais baratas de subir) para as mais longas, com a ordem da playlist no empate. Faixas com taxa escolhida à mão não mudam. Exemplo medido no site: digitando (3:16) + 30 s + 10 s em 4 MB → base 22 kHz, as duas curtas sobem para 32 kHz, ocupando 3,05 de 3,94 MB. Testes em `tests/js/dsp.test.mjs` (total ≤ orçamento, só um degrau, as que sobem são as mais curtas).
- **Volume**: LUFS a -14, com o ajuste perceptivo nas taxas baixas (ver acima).
- **8.4 Fim de faixa**: rampa de 50 ms até zero no fim de cada faixa (no pipeline, depois do ganho), para a troca no mesmo anel não estalar.

**VALIDADO**: 26 testes de unidade (LUFS, normalização, pré-ênfase automática, piso, rampa), `make test` completo no Mesen2 e o site regerado. **Ouvido**: as escolhas acima, nos trechos da `digitando` renderizados pelo modelo do DSP (`dsp_model.py render`), num navegador. **NÃO VALIDADO**: outras músicas (só a `digitando` foi ouvida); o +3 dB perceptivo das taxas baixas (não ouvido isolado); a ROM no hardware ou com saída real do emulador (foi ouvida a simulação do DSP, que reproduziu o Mesen com SNR de 63 a 78 dB num port real, segundo a skill).

**Pronto** (critério da etapa): o usuário aprovou os padrões de taxa e pré-ênfase depois de ouvir.

---

## Etapa 9 — Testes e validação

### 9.1 Pirâmide
| Nível | O que | Onde |
|---|---|---|
| Unidade | BRR JS, FIR, alocador, checksum, parser ID3, auto-ajuste | Node |
| Integração | gerar ROM → Mesen2 headless → ler WRAM/DSP | `tools/run_mesen.sh` |
| Áudio | captura do DSP == simulação do BRR | `dsp_trace_diff.py` |
| Interface | capturas de tela de estados (parado, tocando, pausado, playlist longa) | Mesen2 headless |
| Longo | 30 min tocando, sem subfluxo | Mesen2 headless |

### 9.2 Casos obrigatórios
- 1 faixa curta (5 s), 1 faixa muito longa (20 min, 8 kHz), 30 faixas, faixa de silêncio, faixa só com grave.
- Seek em 0 %, 50 %, 99 %. Pause por 10 s. Troca de faixa rápida (20 *next* seguidos).
- ROM 4 MB cheia (99 %), ROM 8 MB com fronteira `$FF→$41`.
- Região: confirmar se o relógio do player bate com o tempo real de áudio (PAL fica fora do escopo; o cabeçalho declara NTSC).

### 9.3 O que declarar no relatório final
- **VALIDADO:** o que passou no Mesen2 (com versão).
- **NÃO VALIDADO:** console real, flashcarts, ExHiROM em flashcarts, bsnes (se não testado).
- Nada de "funciona" sem dizer onde foi testado.

### 9.4 Resultado da etapa 9 (2026-12-19)

Rodado neste ambiente: Mesen2 sem interface (`--testrunner`, NTSC; a versão exata do binário em `~/.local/share/snes-tools/mesen` **não foi registrada**), ca65/ld65 e asar locais.

**VALIDADO** (todos com 0 subfluxos e 0 erros de handshake):

| Caso (9.2) | Teste | Resultado |
|---|---|---|
| Unidade (BRR, DSP, alocador, checksum, ID3, auto-ajuste, LUFS) | `node --test tests/js/*.test.mjs` | 28 de 28 |
| Cabeçalhos HiROM e ExHiROM | `verify_header.py` | ok |
| Player, borda (faixas de 0,3 s, botões aleatórios), underrun, letreiros, interface, tela | `make test` | passou |
| ROM 8 MB com faixa atravessando `$FF`→`$41`, seek antes e depois da fronteira | `make test-ex8` + `check_ring.py` | anel ok |
| Faixa de 20 min a 8 kHz, silêncio, só grave (40 Hz), faixa de 5 s | `make test-stress` | passou |
| Seek em 0 %, 50 % e 99 % | `stress_test.lua` | ok (ver nota) |
| Pausa de 10 s e retomada na mesma posição | `stress_test.lua` | ok |
| 20 "próxima" seguidos | `stress_test.lua` | ok |
| 30 faixas (lista rola, volta ao topo/fim) | `many_test.lua` | ok |
| ROM de 4 MB cheia (99,8 %), lê até o banco `$FF`, para ao fim | `fullrom_test.lua` | ok |
| Nenhuma escrita no PPU fora da janela de V-blank/forced blank | `ppu_audit.lua` no stress | 0 de 4372 |
| 10 min tocando, 59 trocas de faixa | `make test-long` | ok; relógio do player +0,7 s |
| 30 min tocando em modo ALL (110000 quadros) | `make test-30min` | ok; folga mínima do anel 986; relógio do player +1,4 s |
| Triagem do BRR (`dsp_model.py check`, `validar_brr.py`) | fixtures `musica30s` e `sweep` | 0 estouros da gaussiana |

**Correções feitas nesta revisão** (eram falhas dos *testes*, não do player):
1. `stress_test.lua` exigia 595–610 s depois de 60 apertos de "Right". O seek relativo alinha **para baixo no keyframe** (D6, ~0,5 s a 8 kHz), então cada +10 s rende ~9,6 s: medido 577 s. A tolerância passou a 565–605 s e o teste de 99 % usa 64 apertos, exigindo 1175–1199 s ainda na faixa 0 (a versão com mais apertos deixava a faixa terminar sozinha e trocar de faixa, o que mascarava o teste).
2. `long_test.lua` quebrava no `string.format("%d")` com tempo fracionário depois da primeira troca de faixa (só aparecia em testes com mais de uma faixa, como o de 30 min). Passou a `%.0f`.

**Achados que ficam registrados**:
- **Deriva do relógio**: o tempo mostrado pelo player adianta ~0,08 % em relação ao tempo emulado (+0,7 s em 10 min, +1,4 s em 30 min). O teste de 30 min passa por pouco (tolerância 1,5 s); a ~35 min estouraria. Não afeta o áudio, só o contador.
- **Seek relativo perde até um keyframe por passo**: o contador anda ~4 % menos que os 10 s anunciados em apertos repetidos.

**NÃO VALIDADO**:
- Nível "Áudio" da pirâmide (9.1): `dsp_trace_diff.py` compara escritas no DSP do simulador com as do emulador, mas o driver de streaming escreve no DSP segundo a posição de leitura, e não há simulador desse driver. Fica só a triagem do BRR e o SNR de 63–78 dB do modelo do DSP citado na 8.5.
- Região: só NTSC (o cabeçalho declara NTSC; PAL fora do escopo). O relógio foi comparado com o tempo emulado, não com um console.
- Console real, flashcarts (incluindo ExHiROM neles), bsnes, qualquer outro emulador.
- Audição de seek/pausa (clique ao recomeçar de keyframe), de outras músicas além da `digitando`, e de faixas > 36 min (índice do espectro de 16 bits).
- Versão do Mesen2 não registrada; Firefox/Safari para o site.

### 9.5 Primeiro teste em console real: leitura errada da porta 0 (2026-12-25)

**Relato do usuário** (ROM de 4 MB gerada pelo site, cartucho repro que ele usa com outros jogos, gravado sem erros): no SNES 1-chip a interface funciona e os botões respondem, mas não sai som e o relógio fica em 00:00; num SupaBoy (clone portátil) toca, mas o som sai como ruído estourado. No Mesen2 a mesma ROM toca bem.

**Causa** [GERAL + reproduzida por injeção no emulador; a correção funcionou em console, ver abaixo]: o driver lia a porta 0 (`$F4`) uma única vez. Num console, a leitura feita no instante em que o 65816 escreve a porta pode devolver bits do valor antigo misturados com os do novo (o emulador nunca faz isso). O valor errado era aceito como um pacote novo, e como o protocolo não tem ressincronismo (3 pacotes = 1 bloco, comando só entre blocos), **uma única leitura errada estraga tudo até o próximo RESTART**:
- se cai durante a pré-carga (os 750 apertos antes do PLAY): o driver fica um pacote adiantado, engole o PLAY como se fosse dado e fica preso em `rxpkt` esperando o resto do bloco. Não toca, não processa tiques, a posição devolvida fica em 0: interface viva, mudo, relógio em 00:00, sem subfluxo nem erro de porta. É o sintoma do 1-chip.
- se cai depois do PLAY: o anel fica desalinhado de 3 bytes (cabeçalhos de BRR lidos de bytes de dados) e o DSP toca lixo, com tudo o mais parecendo normal. É o sintoma do SupaBoy.

O mesmo defeito já tinha aparecido num console real em outro projeto do usuário (lição "leitura de porta no instante da escrita" da skill `snes-criacao`); a referência da `snes-otimizacao` que diz que a leitura é atômica está errada para console.

**Correção** (`rom/spc/driver.s`): o driver só aceita um valor novo da porta 0 quando duas leituras seguidas batem (em `main`, em `rxpkt` e na leitura inicial). O 65816 já escrevia as portas 1–3 antes da porta 0, então os dados estão estáveis quando o contador muda. O lado do 65816 não mudou: a espera do eco só compara com o valor esperado (um valor misturado apenas adia a detecção) e a posição tem checksum com releitura.

**Diagnóstico na própria ROM** (para o próximo teste em console, sem regravar duas vezes): **L+R juntos** liga/desliga uma linha em hexadecimal na linha 16 da tela, `Eee Uuu Rfrrr Wwwww=xxxx Ggggg`:
- `E` erros de porta do 65816 (timeout do eco, checksum da posição); `U` subfluxos;
- `R` flags do driver (2 = tocando, 1 = subfluxo) + posição de leitura de 12 bits (tem de andar enquanto toca);
- `W` blocos recebidos pelo driver `=` blocos enviados pelo 65816 (iguais, ou 1 de diferença; `EEEE` = o driver não respondeu);
- `G` leituras da porta 0 rejeitadas pela leitura dupla. **`G` > 0 num console confirma a causa**; no emulador é sempre 0.
Para isso o driver ganhou o comando 7 (QUERY: devolve uma palavra da página zero, checksum com `$A5`) e o contador `glitch` (`$20`). O formato da ROM, o manifesto (fora `fontOffset`, que andou com o tamanho do driver) e as decisões D1–D10 não mudaram.

**VALIDADO** (Mesen2 sem interface; a falha é **injetada** por `tests/portglitch_test.lua`, que devolve `antigo | novo` na 1ª leitura feita até 3 ciclos do SPC700 depois de uma escrita, nos dois sentidos):

| Caso | Driver antigo | Driver corrigido |
|---|---|---|
| `build/play.sfc`, 15 s, leituras erradas do SPC700 | 62 leituras erradas: driver com blocos a mais, anel todo diferente da ROM, `state` = tocando, 0 subfluxos, 0 erros | 34 injetadas (e 22396 no sentido do 65816): anel igual à ROM, 0 subfluxos, 0 erros, `G` = `$1F` |
| ROM do usuário, **uma** leitura errada na pré-carga (`GLITCH_AT=100` ou `300`) | driver parado, envelope 0, relógio em 0 s até o fim do teste, botões/estado normais | passou, `G` = 1 |
| ROM do usuário, **uma** leitura errada depois do PLAY (`GLITCH_MAX=1`) | anel todo diferente da ROM pelo resto do teste, relógio andando | (coberto pelo caso geral: 171 injetadas, passou) |
| Só o 65816 lendo errado (`GLITCH_DIR=2`, 14186 leituras) | passou | passou |
| Estado de power-on aleatório (WRAM, ARAM, registradores do DSP, por Lua) | — | transporte íntegro, vozes 1–7 com envelope 0 (teste avulso, não entrou no `make test`) |

- `make test` completo passou (28 de 28 unitários, cabeçalhos, tela, player, underrun, `portglitch_test`, borda, letreiros, interface 4 e 8 MB, ExHiROM com `check_ring.py`).
- Custo da leitura dupla (`make test-perf`, faixa inteira da `digitando`): a 32 kHz a média foi de 0,637 para 0,664 do quadro e o pior quadro de 0,813 para 0,851; 22 kHz de 0,476 para 0,496. Nenhum quadro atrasado, 0 subfluxos, folga mínima 842 (era 834).
- O teste entrou no `make test`. `GLITCH_DIR`, `GLITCH_N`, `GLITCH_MAX`, `GLITCH_AT` e `JANELA` servem para investigar (com `GLITCH_MAX`/`GLITCH_AT` e o driver antigo reproduzem-se os dois sintomas).

**CONFIRMADO PELO USUÁRIO** (2026-12-25): com a ROM corrigida (mesmas faixas), "agora deu certo" no hardware. Linha de diagnóstico lida no SupaBoy: `E00 U00 R288E W7C76=7C76 G02AD` (transcrita à mão pelo usuário). `G` = `$02AD` = 685 leituras erradas da porta 0 rejeitadas: **a causa está confirmada nesse console**. Sem erros de porta nem subfluxos, blocos enviados = recebidos, 1000 blocos (`$C76 - $88E`) de folga no anel. No SNES 1-chip o valor de `G` ainda não foi informado.

**NÃO VALIDADO / inferido**:
- Que a leitura errada também é a causa no SNES 1-chip: falta o valor de `G` nele (no SupaBoy está confirmada, ver acima). A injeção mostra que **uma** leitura errada basta para cada sintoma e que o driver novo a tolera; a forma real do erro (OR dos bits, duração) é um modelo.
- Por que um console emudece e o outro toca lixo: a explicação (momento em que cai a primeira leitura errada) é inferência.
- Hipóteses descartadas só por análise/emulador, não em console: estado inicial de DSP/ARAM (o driver escreve todos os registradores que usa; passou com estado aleatório), deriva do estimador (timer e DSP usam o mesmo cristal), decodificação do BRR (o Mesen2 segue o DSP real; a ROM toca bem nele), FastROM (o código e a tela rodam do mesmo chip na mesma velocidade e funcionam), cabeçalho/tamanho (ROM de 4 MB, `verify_header.py` ok, template idêntico ao do repositório).
- A linha de diagnóstico e o comando QUERY só foram vistos no emulador.

---

## Etapa 10 — Empacotamento e entrega

### 10.1 Site
- Build: compilar os templates, gerar `manifest.json`, embutir em base64 em `web/templates/` (script `tools/embed_templates.mjs`).
- Estático, sem servidor: abre por `file://` ou hospedagem simples. Sem *cookies*, sem rede.
- *Service worker* opcional para uso offline.

### 10.2 Conteúdo legal
- Os templates **não contêm música nem jogos**. Só o player e a fonte, ambos de autoria própria ou com licença livre.
- Aviso na página: o gerador roda localmente; o usuário é responsável pelos arquivos que envia.
- Não publicar ROMs geradas com música do usuário.

### 10.3 Documentação
- `README`: como usar, limites (taxa × tempo), compatibilidade (4 MB × 8 MB), controles do joypad.
- Tabela "quantos minutos cabem" já gerada por `fit.js`.

### 10.4 CI local
- `make test` roda: unidade → build dos templates → ROM de exemplo → Mesen2 headless → comparação de áudio.

---

## Etapa 11 — Extras (só depois do núcleo estável)

| Extra | Observação |
|---|---|
| Estéreo (2 vozes L/R) | Dobra ROM e CPU; a taxa máxima cabível cai pela metade. Seletor "mono/estéreo" no site. |
| FastROM (`$35`) | Pouco ganho num player; só se a UI precisar de CPU. |
| Mouse SNES | Clique nos botões e na barra de seek. |
| Modos de visualização | Barras / osciloscópio / VU, alternados por botão. |
| Salvar configuração (SRAM) | Volume, modo repeat/shuffle, última faixa. Exige bateria no flashcart. |
| Modo **MSU-1** | PCM 44,1 kHz estéreo sem BRR; só emuladores e FXPAK. Qualidade bem maior, compatibilidade bem menor. É um produto separado, não uma opção desta ROM. |
| Importar playlist (M3U) | Ordem das faixas por arquivo de texto. |

---

## Riscos e mitigação

| Risco | Prob. | Impacto | Mitigação |
|---|---|---|---|
| Streaming a 32 kHz não cabe na CPU junto com a UI | média | alto | Etapa 1 mede isso primeiro. Plano B: HDMA (1.7) ou limitar a 22 kHz. |
| Bugs de streaming conhecidos (HDMA, timeout, anel) | média | alto | Aplicar as correções da lista da skill desde o primeiro código. |
| Encoder BRR do JS divergir do Python | média | médio | Teste byte a byte (4.10). |
| ExHiROM não aceito por algum emulador ou flashcart | média | médio | Opção 4 MB sempre disponível, aviso no site. |
| Seek e pause com estalo | média | médio | Keyframes (D6) e teste dedicado. |
| Som "abafado" em taxas baixas | alta | médio | Pré-ênfase, A/B e expectativa clara no site. |
| V-blank estourando com espectro + playlist | média | médio | Atualizações em lote, medição, divisão em quadros. |
| Tempo de codificação longo no navegador | média | baixo | Worker pool, barra de progresso, cancelamento. |
| Geração de ROM de 8 MB e memória do navegador | baixa | baixo | Processar faixa a faixa, liberar PCM após o BRR. |

---

## Ordem de execução e marcos

| Marco | Etapas | Entrega verificável |
|---|---|---|
| M1 — "toca" | 1 | ROM mínima toca 60 s a 32 kHz, captura == simulação |
| M2 — "gera" | 2, 3, 4 | Site gera ROM 4 MB com N faixas, toca sem UI |
| M3 — "é um player" | 5 | Playlist, pause, seek e volume funcionando |
| M4 — "é um Winamp" | 6 | UI completa com espectro e marquee |
| M5 — "8 MB" | 7 | ExHiROM validado no Mesen2 |
| M6 — "bom de ouvir" | 8 | Padrões de qualidade aprovados pelo ouvido |
| M7 — "entregável" | 9, 10 | Relatório VALIDADO / NÃO VALIDADO, site empacotado |

A etapa 1 decide a viabilidade. Cada marco termina com um teste automático e uma entrada neste arquivo dizendo o que foi medido.
