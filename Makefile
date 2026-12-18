# SNESAMP - build. `make` gera build/hirom4.sfc (template sem musica) e build/manifest.json.
ASAR ?= $(HOME)/.local/share/snes-tools/bin/asar
CA65 ?= ca65
LD65 ?= ld65
B = build
OBJ = $(B)/main.o $(B)/player.o $(B)/ppu.o $(B)/ui.o $(B)/data.o

all: $(B)/hirom4.sfc $(B)/manifest.json

$(B)/manifest.json: $(B)/hirom4.sfc tools/make_manifest.py
	python3 tools/make_manifest.py $(B)/labels.txt $@ hirom4

# ROM com a tabela de faixas de tests/tracks_demo.json (referencia em Python do gerador; tela de teste)
demo: all
	python3 tools/inject_table.py $(B)/hirom4.sfc $(B)/manifest.json tests/tracks_demo.json $(B)/demo.sfc --expected $(B)/expected_screen.txt

# ROM de teste do player: 3 faixas reais pelo gerador em JS (mesmo codigo do site), com keyframes e espectro
play: all tests/fixtures/musica30s.wav
	mkdir -p $(B)/play
	ffmpeg -v error -y -t 20 -i tests/fixtures/musica30s.wav -ac 1 -ar 32000 $(B)/play/a.wav
	ffmpeg -v error -y -ss 20 -t 5 -i tests/fixtures/musica30s.wav -ac 1 -ar 32000 $(B)/play/b.wav
	ffmpeg -v error -y -ss 25 -t 5 -i tests/fixtures/musica30s.wav -ac 1 -ar 32000 $(B)/play/c.wav
	node tools/make_rom.mjs $(B)/play.sfc $(B)/play/a.wav $(B)/play/b.wav $(B)/play/c.wav --pitches 0x800,0x400,0x1000

# ROM de casos de borda: faixas de 0,3 s (varias fronteiras pendentes na fila), uma marcada "pular"
edge: all tests/fixtures/musica30s.wav
	mkdir -p $(B)/edge
	for i in 0 1 2 3; do ffmpeg -v error -y -ss $$((i*3)) -t 0.3 -i tests/fixtures/musica30s.wav -ac 1 -ar 32000 $(B)/edge/e$$i.wav; done
	ffmpeg -v error -y -ss 12 -t 4 -i tests/fixtures/musica30s.wav -ac 1 -ar 32000 $(B)/edge/long.wav
	node tools/make_rom.mjs $(B)/edge.sfc $(B)/edge/e0.wav $(B)/edge/e1.wav $(B)/edge/e2.wav $(B)/edge/e3.wav $(B)/edge/long.wav --pitches 0x300,0x400,0x800,0x1000,0x580 --skip 2

$(B)/driver.raw: rom/spc/driver.s
	@mkdir -p $(B)
	$(ASAR) $< $@
$(B)/driver.bin: $(B)/driver.raw
	tail -c +769 $< > $@          # $0300: o asar grava desde o endereco 0

$(B)/font.bin $(B)/palette.bin: tools/gen_gfx.py rom/gfx/font8x8_basic.h
	@mkdir -p $(B)
	python3 tools/gen_gfx.py $(B)

$(B)/main.o: rom/src/main.s rom/src/hw.inc
	@mkdir -p $(B)
	$(CA65) -g -I rom/src -o $@ $<

$(B)/player.o: rom/src/player.s rom/src/hw.inc $(B)/driver.bin
	$(CA65) -g -I rom/src --bin-include-dir $(B) -o $@ $<

$(B)/ppu.o: rom/src/ppu.s rom/src/hw.inc $(B)/font.bin $(B)/palette.bin
	$(CA65) -g -I rom/src --bin-include-dir $(B) -o $@ $<

$(B)/ui.o: rom/src/ui.s rom/src/hw.inc
	$(CA65) -g -I rom/src -o $@ $<

$(B)/data.o: rom/src/data.s
	$(CA65) -g -I rom/src -o $@ $<

$(B)/hirom4.sfc: $(OBJ) rom/cfg/hirom4.cfg tools/fix_checksum.py
	$(LD65) -C rom/cfg/hirom4.cfg -o $@ -Ln $(B)/labels.txt -m $(B)/hirom4.map $(OBJ)
	python3 tools/fix_checksum.py $@ 0xFFC0

# testes: unidade (Node), cabecalho, tela (lista de faixas) e player (Mesen2 sem interface)
test: demo play edge
	node --test tests/js/*.test.mjs
	python3 tools/verify_header.py $(B)/hirom4.sfc 0xFFC0
	EXPECTED=$(B)/expected_screen.txt tools/run_mesen.sh $(B)/demo.sfc $(B)/out tests/screen_test.lua
	EXPECTED=tests/expected_empty.txt tools/run_mesen.sh $(B)/hirom4.sfc $(B)/out tests/screen_test.lua
	SHUF_EXPECT=$$(python3 tools/shuffle_ref.py 3 0xACE1 0) SHUF_EXPECT2=$$(python3 tools/shuffle_ref.py 3 0xACE1 2) tools/run_mesen.sh $(B)/play.sfc $(B)/play/out tests/player_test.lua
	tools/run_mesen.sh $(B)/play.sfc $(B)/play/out tests/underrun_test.lua
	tools/run_mesen.sh $(B)/edge.sfc $(B)/edge/out tests/edge_test.lua

# 10 min de emulacao (36000 quadros): deriva do relogio, trocas de faixa, sem subfluxo
test-long: play
	TIMEOUT=900 tools/run_mesen.sh $(B)/play.sfc $(B)/play/out tests/long_test.lua

# template do site (sem musica) + pacote de JS classico em web/dist/site.js
site:
	$(MAKE) B=build/site
	node tools/build_site.mjs build/site/hirom4.sfc build/site/manifest.json

clean:
	rm -rf $(B)
.PHONY: all clean test test-long demo play edge site
