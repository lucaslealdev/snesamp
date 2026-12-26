# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## O que é

SNESAMP: player de música estilo Winamp para SNES + gerador de ROM que roda 100% no navegador. O usuário solta MP3/WAV, o site converte para BRR e injeta as faixas num template de ROM (`.sfc`), que toca por streaming. `PLANO.md` (em português, longo) é o documento de projeto: decisões congeladas (D1–D10), resultado e o que foi/não foi validado de cada etapa. Consulte-o antes de mudar formatos, taxas ou mapeamento de memória. Texto de código e commits é em português.

## Comandos

Toolchain externa: `ca65`/`ld65` (65816), `asar` (SPC700, padrão em `~/.local/share/snes-tools/bin/asar`, sobrescreva com `ASAR=`), `node`, `python3`, `ffmpeg`, e Mesen2 sem interface via scripts das skills `snes-otimizacao` (`tools/run_mesen.sh` os localiza em `~/.claude/plugins/...`).

- `make` — gera `build/hirom4.sfc` (4 MB) e `build/exhirom8.sfc` (8 MB) **sem música** (templates) + `manifest.json`/`manifest8.json` (labels do linker → offsets).
- `make test` — suíte completa: verificação de cabeçalho, testes unitários Node, e vários roteiros Lua no Mesen2 sem interface. Lento.
- `node --test tests/js/*.test.mjs` — só os testes unitários do JS; um arquivo: `node --test tests/js/brr.test.mjs`.
- Um teste no emulador: `[VAR=...] tools/run_mesen.sh <rom.sfc> <pasta_saida> tests/<nome>_test.lua` (variáveis como `FRAMES`, `TIMEOUT`, `LABELS`, `EXPECTED` pelo ambiente; para ROM de 8 MB use `LABELS=$PWD/build/labels8.txt`). Veja no `Makefile` a receita do alvo para saber qual ROM e variáveis cada teste espera.
- Alvos auxiliares: `demo`, `play`, `edge`, `ex8` (ROMs de teste), `test-ex8`, `test-stress`, `test-30min`, `test-long`, `test-perf` (lentos, medem CPU/deriva).
- `make test-msu` — variante do cartucho sd2snes (`build/msu64.sfc`); um caso só: `make test-msu MSU_CASES=modos`.
- `make site` — template + pacote clássico `web/dist/site.js` (via `tools/build_site.mjs`).
- Gerar ROM pela linha de comando (mesmo código do site, decodifica com ffmpeg): `node tools/make_rom.mjs saida.sfc a.mp3 b.wav [--size 8] [--pitch 0x800 | --pitches ...] [--skip 2,5]`.

`*.sfc`, `*.mp3`, `build/` e os WAVs de `tests/fixtures/` estão no `.gitignore` (não versionar música do usuário nem ROMs geradas). Já `web/dist/site.js` **é versionado**: o GitHub Pages (`.github/workflows/pages.yml`) publica `web/` como está, então rode `make site` e commite o resultado depois de mexer na ROM ou em `web/js/`.

- `tools/make_showcase.sh` — EP sintético (tons do ffmpeg) + capturas do player em `web/img/` usadas no README e na página; `tools/browser_shot.mjs` fotografa a página (Brave/CDP).

## Arquitetura

Pipeline em duas metades que precisam concordar em formato binário:

1. **Template da ROM** (`rom/`): `rom/src/*.s` (ca65, 65816: `main`, `player`, `ppu`, `ui`, `data`), `rom/spc/driver.s` (asar, SPC700; vira `build/driver.bin` e é embutido em `player.s`), `rom/cfg/*.cfg` (linker) e cabeçalhos `hdr_hirom4.s`/`hdr_exhirom8.s`. Os dois templates compartilham o mesmo código e diferem só em cfg/cabeçalho/base de endereços. Gráficos e fonte são gerados por `tools/gen_gfx.py` (de `rom/gfx/`) em `build/` (`font.bin`, `cgram.bin`, `skin.inc`), não são arquivos fonte editados à mão. `tools/fix_checksum.py` roda após o link.
2. **Gerador JS** (`web/js/`, ES modules sem dependências): `pipeline.js` (decodifica → mono → reamostra → pré-ênfase → BRR; encoder em `brr.js`/`brr.worker.js`), `fit.js` (auto-ajuste de taxa ao orçamento de 4/8 MB; taxas definidas por valor de pitch do DSP), `spectrum.js` (FFT), `id3.js`, `rom.js` (`buildRom`: aloca faixas, escreve tabela de 24 B por faixa, títulos, espectro, checksum). `rom.js` localiza tudo pelo **manifesto** gerado do `labels.txt` do linker (`tools/make_manifest.py`), então renomear/mover labels no assembly exige regenerar o manifesto. `web/dist/site.js` embute os templates em base64 + o worker como texto, para funcionar por `file://`.

Variante para o cartucho **sd2snes / FXPAK Pro** (`build/msu64.sfc`, 64 KB): o firmware do cartucho decodifica MP3/WAV do cartão e a ROM só controla, pelos registradores do MSU-1. Usa `player_msu.s`, `data_msu.s`, `hdr_msu64.s` e `cfg/msu64.cfg` no lugar de `player.s` e das tabelas; `ui.s` é compilado com `-D MSU`; playlist, controles e modos são comuns (`order.inc`, `input.inc`, `modes.inc`, `defs.inc`, `mul16.inc`). Os endereços de `data_msu.s` são um contrato com `src/snesamp.h` do repositório do sd2snes: mude os dois juntos. O que está em `.ifdef MSU` não pode mudar as ROMs de 4 e 8 MB.

Streaming em runtime: o 65816 lê BRR da ROM e empurra para um anel na ARAM por handshake de 3 portas (3 apertos = 1 bloco de 9 bytes); o driver SPC700 estima a posição de leitura do DSP com o timer e devolve por 3 portas com checksum; underrun reinicia pelo caminho de RESTART. Detalhes e números medidos em `PLANO.md` §1.10.

Restrições de endereçamento que causam bugs sutis: nenhum bloco BRR atravessa o fim de um banco de 64 KB (7281 blocos/banco, resto `$FF`); código vive em `$C0:8000` (HiROM) e no ExHiROM o DBR é `$80`; faixas de 8 MB atravessam `$FF → $41`.

## Testes

Duas camadas: unitários Node (`tests/js/`, incluindo `rom.test.mjs` e o modelo do DSP em `web/js/dsp.js`) e roteiros Lua para o Mesen2 (`tests/*_test.lua`) que verificam tela, player, underrun, borda, letreiros, UI, ExHiROM, estresse. Python de apoio em `tools/` (`verify_header.py`, `check_ring.py`, `shuffle_ref.py`, `rom_info.py`). A validação automática é só em emulador (Mesen2); em hardware real há apenas um relato do usuário (ROM de 4 MB em cartucho repro, ver `PLANO.md` §9.5).
