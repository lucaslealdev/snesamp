# SNESAMP

### Seu EP num cartucho de Super Nintendo. E um player estilo Winamp para ouvi-lo.

Em 1995 ninguém lançou um álbum em cartucho de SNES. Agora dá.

Você solta alguns MP3 numa página web, baixa um arquivo `.sfc` e abre num emulador (ou num flashcart, num console de verdade). O que aparece na tela é um player inspirado no **Winamp clássico**: display de tempo em sete segmentos, espectro em barras que sobem e descem com a música, busca, volume, botões biselados e playlist com letreiro rolando. Tudo isso desenhado pelo chip de vídeo do SNES, enquanto o processador de som do console toca as suas faixas por *streaming*.

<p align="center">
  <a href="https://www.lucasleal.dev/snesamp/"><b>▶ Gerar a minha ROM agora: www.lucasleal.dev/snesamp</b></a>
</p>

| Parado | Tocando |
|:--:|:--:|
| <img src="web/img/snes-parado.png" alt="Tela do SNESAMP parado: tempo 00:00, playlist com quatro faixas e a primeira selecionada" width="380"> | <img src="web/img/snes-tocando.png" alt="Tela do SNESAMP tocando: tempo correndo, espectro em barras verdes, amarelas e laranjas, busca e volume" width="380"> |
| Display zerado, cursor azul na primeira faixa. | Espectro em tempo real, barra de busca andando, letreiro no título. |

*(Capturas do Mesen2 com um EP de demonstração gerado por código: `tools/make_showcase.sh`.)*

## Como usar

1. Abra **[www.lucasleal.dev/snesamp](https://www.lucasleal.dev/snesamp/)** (ou rode `web/index.html` direto do disco).
2. Arraste as faixas (MP3, OGG, WAV, FLAC, M4A). Renomeie os títulos, reordene, remova.
3. Escolha 4 MB ou 8 MB e clique em **Gerar ROM**. O medidor mostra quanto da ROM a música ocupa.
4. Baixe o `.sfc` e abra no [Mesen2](https://www.mesen.ca/), no bsnes ou num flashcart.

**Nenhum arquivo sai do seu computador.** A decodificação, a conversão e a montagem da ROM acontecem no seu navegador; a página não tem servidor, cookies nem rede.

### Controles no joypad

| Botão | Ação |
|---|---|
| ↑ / ↓ | mover o cursor na playlist |
| A | tocar a faixa do cursor |
| B | pausar / retomar (parado: toca a faixa do cursor) |
| Start | parar |
| L / R | faixa anterior / próxima (dá a volta na playlist) |
| ← / → | voltar / avançar 10 s |
| X / Y | volume (16 níveis) |
| Select | modo de repetição: `OFF → ONE → ALL → SHUF → SH+ALL` |

A ROM não toca sozinha ao ligar: aperte **A**.

## Quanta música cabe?

A taxa de amostragem é escolhida automaticamente para caber: a maior possível entre 32 e 8 kHz. Quanto menor a taxa, mais abafado o som (a pré-ênfase automática compensa um pouco). Valores com espectro ligado:

| Taxa | 4 MB | 8 MB |
|---|---|---|
| 32 kHz | 3,8 min | 7,4 min |
| 22 kHz | 5,5 min | 10,6 min |
| 16 kHz | 7,4 min | 14,5 min |
| 11 kHz | 10,7 min | 20,9 min |
| 8 kHz | 14,5 min | 28,3 min |

Um EP de 15 minutos cabe em 4 MB; um de meia hora cabe em 8 MB, com som claramente "de 8 bits". Isso é o hardware: o SNES toca amostras BRR de 4 bits.

## Por baixo do capô

- **Áudio:** o gerador converte para mono, reamostra, aplica pré-ênfase, normaliza o volume (LUFS) e codifica **BRR** (o formato do DSP do SNES) em JavaScript puro, num Web Worker. A ROM guarda as faixas em sequência.
- **Streaming:** o processador principal (65816) empurra blocos BRR da ROM para um anel de memória do SPC700 por um *handshake* de três portas. O driver do SPC700 estima a posição de leitura do DSP, e o 65816 mantém o anel cheio. Se o anel esvaziar, o player recomeça sozinho.
- **Busca e pausa** usam *keyframes* de BRR (um bloco sem dependência a cada ~0,5 s), então não estalam.
- **Vídeo:** Modo 1, fonte de 8×8 em BG3, espectro, busca, playlist e letreiros, com todas as escritas na PPU dentro do V-blank (auditado por teste).
- **ROMs:** HiROM de 4 MB e ExHiROM de 8 MB, do mesmo código-fonte.
- **Tamanho do site:** um único `web/dist/site.js` (templates de ROM embutidos), que abre até por `file://`.

O diário completo de decisões, medições e do que **não** foi validado está em [`PLANO.md`](PLANO.md).

## O que foi (e o que não foi) testado

- **Testado:** Mesen2 sem interface, NTSC. A suíte inclui faixa de 20 min, 30 faixas, ROM cheia, ROM de 8 MB cruzando a fronteira de bancos, 30 min tocando sem *underrun* e deriva do relógio medida (+0,08 %).
- **Não testado:** console real, flashcarts (em especial ExHiROM de 8 MB, que varia por modelo), bsnes, PAL, Firefox e Safari na página. Se você testar num deles, abra uma *issue* contando o resultado.

## Compilar e testar

Requisitos: `ca65`/`ld65` ([cc65](https://cc65.github.io/)), [`asar`](https://github.com/RPGHacker/asar), Node 20+, Python 3, `ffmpeg` e o Mesen2 (para os testes de emulador; os scripts esperam o ambiente das skills `snes-*` descritas em `CLAUDE.md`).

```bash
make                 # templates da ROM (build/hirom4.sfc e build/exhirom8.sfc, sem música)
make site            # pacote do site em web/dist/site.js (versionado)
make test            # suíte completa (lenta: roda o Mesen2 sem interface)
node --test tests/js/*.test.mjs   # só os testes do gerador
node tools/make_rom.mjs saida.sfc faixa1.mp3 faixa2.mp3 [--size 8]   # gerar pela linha de comando
tools/make_showcase.sh            # EP sintético + capturas de tela do player
```

Depois de mexer na ROM ou no site, rode `make site` e versione o `web/dist/site.js`: é ele que o GitHub Pages publica (veja `.github/workflows/pages.yml`).

## Direitos autorais

Os templates de ROM **não contêm música nem jogos**: só o player. A ROM que você gera contém o que você enviou, então não a publique se a música não for sua.

Fontes: Pixel Operator Mono 8 (CC0, Jayvee Enaguas) e font8x8 (domínio público).

**Licença do código:** ainda a definir pelo autor.
