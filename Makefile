# SNESAMP - build. `make` gera build/hirom4.sfc (template sem musica) e build/manifest.json.
ASAR ?= $(HOME)/.local/share/snes-tools/bin/asar
CA65 ?= ca65
LD65 ?= ld65
B = build
OBJ = $(B)/main.o $(B)/player.o $(B)/ppu.o $(B)/ui.o $(B)/data.o

all: $(B)/hirom4.sfc $(B)/manifest.json $(B)/exhirom8.sfc $(B)/manifest8.json $(B)/msu64.sfc

$(B)/manifest.json: $(B)/hirom4.sfc tools/make_manifest.py
	python3 tools/make_manifest.py $(B)/labels.txt $@ hirom4
$(B)/manifest8.json: $(B)/exhirom8.sfc tools/make_manifest.py
	python3 tools/make_manifest.py $(B)/labels8.txt $@ exhirom8

# ROM com a tabela de faixas de tests/tracks_demo.json (referencia em Python do gerador; tela de teste)
demo: all
	python3 tools/inject_table.py $(B)/hirom4.sfc $(B)/manifest.json tests/tracks_demo.json $(B)/demo.sfc --expected $(B)/expected_screen.txt

# ROM de teste do player: 3 faixas reais pelo gerador em JS (mesmo codigo do site), com keyframes e espectro
play: all tests/fixtures/musica30s.wav
	mkdir -p $(B)/play
	ffmpeg -v error -y -t 20 -i tests/fixtures/musica30s.wav -ac 1 -ar 32000 $(B)/play/a.wav
	ffmpeg -v error -y -ss 20 -t 5 -i tests/fixtures/musica30s.wav -ac 1 -ar 32000 $(B)/play/b.wav
	ffmpeg -v error -y -ss 25 -t 5 -i tests/fixtures/musica30s.wav -ac 1 -ar 32000 "$(B)/play/c - faixa com um titulo bem comprido.wav"
	node tools/make_rom.mjs $(B)/play.sfc $(B)/play/a.wav $(B)/play/b.wav "$(B)/play/c - faixa com um titulo bem comprido.wav" --pitches 0x800,0x400,0x1000
	node tools/make_rom.mjs $(B)/play8.sfc $(B)/play/a.wav $(B)/play/b.wav "$(B)/play/c - faixa com um titulo bem comprido.wav" --pitches 0x800,0x400,0x1000 --size 8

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

$(B)/font.bin $(B)/cgram.bin $(B)/skin.inc: tools/gen_gfx.py rom/gfx/font8x8_basic.h
	@mkdir -p $(B)
	python3 tools/gen_gfx.py $(B)

$(B)/main.o: rom/src/main.s rom/src/hw.inc
	@mkdir -p $(B)
	$(CA65) -g -I rom/src -o $@ $<

COMMON = $(addprefix rom/src/,hw.inc defs.inc modes.inc mul16.inc order.inc input.inc)
$(B)/player.o: rom/src/player.s $(COMMON) $(B)/driver.bin
	$(CA65) -g -I rom/src --bin-include-dir $(B) -o $@ $<

$(B)/ppu.o: rom/src/ppu.s rom/src/hw.inc $(B)/font.bin $(B)/cgram.bin $(B)/skin.inc
	$(CA65) -g -I rom/src -I $(B) --bin-include-dir $(B) -o $@ $<

$(B)/ui.o: rom/src/ui.s rom/src/hw.inc $(B)/skin.inc
	$(CA65) -g -I rom/src -I $(B) -o $@ $<

$(B)/data.o: rom/src/data.s
	$(CA65) -g -I rom/src -o $@ $<

$(B)/hdr_hirom4.o: rom/src/hdr_hirom4.s
	$(CA65) -g -o $@ $<
$(B)/hdr_exhirom8.o: rom/src/hdr_exhirom8.s
	$(CA65) -g -o $@ $<

$(B)/hirom4.sfc: $(OBJ) $(B)/hdr_hirom4.o rom/cfg/hirom4.cfg tools/fix_checksum.py
	$(LD65) -C rom/cfg/hirom4.cfg -o $@ -Ln $(B)/labels.txt -m $(B)/hirom4.map $(OBJ) $(B)/hdr_hirom4.o
	python3 tools/fix_checksum.py $@ 0xFFC0
$(B)/exhirom8.sfc: $(OBJ) $(B)/hdr_exhirom8.o rom/cfg/exhirom8.cfg tools/fix_checksum.py
	$(LD65) -C rom/cfg/exhirom8.cfg -o $@ -Ln $(B)/labels8.txt -m $(B)/exhirom8.map $(OBJ) $(B)/hdr_exhirom8.o
	python3 tools/fix_checksum.py $@ 0x40FFC0

# variante para o cartucho sd2snes / FXPAK Pro: o firmware decodifica a musica do cartao, a ROM so controla (MSU-1)
MSU_OBJ = $(B)/main.o $(B)/ppu.o $(addprefix $(B)/msu_,player.o ui.o data.o hdr.o)
$(B)/msu_player.o: rom/src/player_msu.s $(COMMON)
	$(CA65) -g -D MSU -I rom/src -o $@ $<
$(B)/msu_ui.o: rom/src/ui.s rom/src/hw.inc $(B)/skin.inc
	$(CA65) -g -D MSU -I rom/src -I $(B) -o $@ $<
$(B)/msu_data.o: rom/src/data_msu.s
	$(CA65) -g -o $@ $<
$(B)/msu_hdr.o: rom/src/hdr_msu64.s
	$(CA65) -g -o $@ $<
$(B)/msu64.sfc: $(MSU_OBJ) rom/cfg/msu64.cfg tools/fix_checksum.py
	$(LD65) -C rom/cfg/msu64.cfg -o $@ -Ln $(B)/labels_msu.txt -m $(B)/msu64.map $(MSU_OBJ)
	python3 tools/fix_checksum.py $@ 0xFFC0

# testes: unidade (Node), cabecalho, tela (lista de faixas) e player (Mesen2 sem interface)
test: demo play edge ex8 test-msu
	python3 tools/verify_header.py $(B)/exhirom8.sfc 0x40FFC0
	node --test tests/js/*.test.mjs
	python3 tools/verify_header.py $(B)/hirom4.sfc 0xFFC0
	EXPECTED=$(B)/expected_screen.txt tools/run_mesen.sh $(B)/demo.sfc $(B)/out tests/screen_test.lua
	EXPECTED=tests/expected_empty.txt tools/run_mesen.sh $(B)/hirom4.sfc $(B)/out tests/screen_test.lua
	SHUF_EXPECT=$$(python3 tools/shuffle_ref.py 3 0xACE1 0) SHUF_EXPECT2=$$(python3 tools/shuffle_ref.py 3 0xACE1 2) tools/run_mesen.sh $(B)/play.sfc $(B)/play/out tests/player_test.lua
	tools/run_mesen.sh $(B)/play.sfc $(B)/play/out tests/underrun_test.lua
	tools/run_mesen.sh $(B)/play.sfc $(B)/play/out tests/portglitch_test.lua
	tools/run_mesen.sh $(B)/edge.sfc $(B)/edge/out tests/edge_test.lua
	tools/run_mesen.sh $(B)/play.sfc $(B)/play/out tests/marquee_test.lua
	T_BTN_PREV=$$(grep T_BTN_PREV $(B)/skin.inc | cut -d' ' -f3) T_ST_STOP=$$(grep T_ST_STOP $(B)/skin.inc | cut -d' ' -f3) tools/run_mesen.sh $(B)/play.sfc $(B)/play/out tests/ui_test.lua
	T_BTN_PREV=$$(grep T_BTN_PREV $(B)/skin.inc | cut -d' ' -f3) T_ST_STOP=$$(grep T_ST_STOP $(B)/skin.inc | cut -d' ' -f3) LABELS=$(CURDIR)/$(B)/labels8.txt tools/run_mesen.sh $(B)/play8.sfc $(B)/play/out8 tests/ui_test.lua
	LABELS=$(CURDIR)/$(B)/labels8.txt EXPECTED=tests/expected_empty.txt tools/run_mesen.sh $(B)/exhirom8.sfc $(B)/out tests/screen_test.lua
	$(MAKE) test-ex8

# variante do sd2snes: o roteiro faz o papel do firmware; depois, com o MSU-1 do Mesen2
MSU_CASES = geral modos erros vazia semcore cheia
test-msu: $(B)/msu64.sfc
	mkdir -p $(B)/msu
	python3 tools/verify_header.py $(B)/msu64.sfc 0xFFC0
	for c in $(MSU_CASES); do CASE=$$c LABELS=$(CURDIR)/$(B)/labels_msu.txt tools/run_mesen.sh $(B)/msu64.sfc $(B)/msu tests/msu_test.lua || { cat $(B)/msu/msu_$$c.txt; exit 1; }; done
	cp $(B)/msu64.sfc $(B)/msu/real.sfc && : > $(B)/msu/real.msu
	for i in 0 1 2; do { printf 'MSU1\0\0\0\0'; ffmpeg -v error -f lavfi -i "sine=$$((300 + 200 * i)):r=44100:d=1" -ac 2 -f s16le -; } > $(B)/msu/real-$$i.pcm; done
	LABELS=$(CURDIR)/$(B)/labels_msu.txt tools/run_mesen.sh $(B)/msu/real.sfc $(B)/msu tests/msu_real_test.lua; cat $(B)/msu/msu_real.txt

# ROM de 8 MB (ExHiROM) com uma faixa atravessando $FF -> $41
ex8: all
	mkdir -p $(B)/ex8
	node tools/make_rom.mjs $(B)/ex8/ex8.sfc digitando.mp3 tests/fixtures/musica30s.wav tests/fixtures/musica30s.wav --size 8 --pitches 0x1000,0x1000,0x800
	python3 tools/rom_info.py $(B)/ex8/ex8.sfc $(B)/manifest8.json --brr 2 $(B)/ex8/t2.brr
	python3 tools/verify_header.py $(B)/ex8/ex8.sfc 0x40FFC0
test-ex8: ex8
	LABELS=$(CURDIR)/$(B)/labels8.txt tools/run_mesen.sh $(B)/ex8/ex8.sfc $(B)/ex8/out tests/exhirom_test.lua
	python3 tools/check_ring.py $(B)/ex8/out/aram_cruzou.bin $(B)/ex8/t2.brr
	python3 tools/check_ring.py $(B)/ex8/out/aram_seek.bin $(B)/ex8/t2.brr

# Etapa 9: casos obrigatorios (20 min a 8 kHz em 8 MB, silencio, grave, 30 faixas, ROM de 4 MB cheia, 30 min tocando)
stress-roms: all
	mkdir -p $(B)/st
	cd $(B)/st && ffmpeg -v error -y -stream_loop 39 -i ../../tests/fixtures/musica30s.wav -t 1200 -ac 1 -ar 32000 "longa 20 min.wav"
	cd $(B)/st && ffmpeg -v error -y -t 5 -i ../../tests/fixtures/musica30s.wav "curta 5 s.wav"
	cd $(B)/st && python3 ../../tools/make_stress_wavs.py
	node tools/make_rom.mjs $(B)/st/big8.sfc "$(B)/st/longa 20 min.wav" $(B)/st/silencio.wav "$(B)/st/so grave 40 Hz.wav" "$(B)/st/curta 5 s.wav" --size 8
	node tools/make_rom.mjs $(B)/st/many30.sfc $(B)/st/m*.wav
	node tools/make_rom.mjs $(B)/st/full4.sfc digitando.mp3 tests/fixtures/musica30s.wav
test-stress: stress-roms
	LABELS=$(CURDIR)/$(B)/labels8.txt tools/run_mesen.sh $(B)/st/big8.sfc $(B)/st/out tests/stress_test.lua
	tools/run_mesen.sh $(B)/st/many30.sfc $(B)/st/out tests/many_test.lua
	tools/run_mesen.sh $(B)/st/full4.sfc $(B)/st/out tests/fullrom_test.lua
# 30 min tocando em modo ALL na ROM de 8 MB (110000 quadros; ~20 min de tempo real)
test-30min: stress-roms
	LABELS=$(CURDIR)/$(B)/labels8.txt FRAMES=110000 TIMEOUT=3000 tools/run_mesen.sh $(B)/st/big8.sfc $(B)/st/long_out tests/long_test.lua

# 10 min de emulacao (36000 quadros): deriva do relogio, trocas de faixa, sem subfluxo
test-long: play
	TIMEOUT=900 tools/run_mesen.sh $(B)/play.sfc $(B)/play/out tests/long_test.lua

# custo de CPU com a interface (etapa 6.7): uma faixa do digitando.mp3 em 16, 22 e 32 kHz; e a faixa inteira a 32 kHz
test-perf: all
	mkdir -p $(B)/perf
	for p in 0x800 0xB00 0x1000; do node tools/make_rom.mjs $(B)/perf/dig_$$p.sfc digitando.mp3 --pitch $$p >/dev/null && TRACK=0 FRAMES=1200 tools/run_mesen.sh $(B)/perf/dig_$$p.sfc $(B)/perf/out tests/cpu_test.lua && cat $(B)/perf/out/cpu_test.txt; done
	FRAMES=12000 TIMEOUT=900 tools/run_mesen.sh $(B)/perf/dig_0x1000.sfc $(B)/perf/out tests/full_test.lua; cat $(B)/perf/out/full_test.txt

# template do site (sem musica) + pacote de JS classico em web/dist/site.js
site:
	$(MAKE) B=build/site
	node tools/build_site.mjs build/site

clean:
	rm -rf $(B)
.PHONY: all clean test test-long test-perf ex8 test-ex8 stress-roms test-stress test-30min demo play edge site
