# SNESAMP - build. Uso: make [BRR=tests/fixtures/musica30s.brr]
ASAR ?= $(HOME)/.local/share/snes-tools/bin/asar
CA65 ?= ca65
LD65 ?= ld65
BRR  ?= tests/fixtures/musica30s_16k.brr
B = build

all: $(B)/hirom4.sfc $(B)/manifest.json

$(B)/manifest.json: $(B)/hirom4.sfc tools/make_manifest.py
	python3 tools/make_manifest.py $(B)/labels.txt $@ hirom4

# ROM com a tabela de faixas de tests/tracks_demo.json (referencia em Python do gerador)
demo: all
	python3 tools/inject_table.py $(B)/hirom4.sfc $(B)/manifest.json tests/tracks_demo.json $(B)/demo.sfc --expected $(B)/expected_screen.txt

$(B)/driver.raw: rom/spc/driver.s
	@mkdir -p $(B)
	$(ASAR) $< $@
$(B)/driver.bin: $(B)/driver.raw
	tail -c +769 $< > $@          # $0300: o asar grava desde o endereco 0

$(B)/stream.bin $(B)/stream.inc: $(BRR) tools/pack_brr.py
	@mkdir -p $(B)
	python3 tools/pack_brr.py $(BRR) $(B)/stream.bin $(B)/stream.inc

$(B)/font.bin $(B)/palette.bin: tools/gen_gfx.py rom/gfx/font8x8_basic.h
	python3 tools/gen_gfx.py $(B)

$(B)/main.o: rom/src/main.s rom/src/hw.inc $(B)/driver.bin $(B)/stream.bin $(B)/stream.inc
	$(CA65) -g -I rom/src -I $(B) --bin-include-dir $(B) -o $@ $<

$(B)/ppu.o: rom/src/ppu.s rom/src/hw.inc $(B)/font.bin $(B)/palette.bin
	$(CA65) -g -I rom/src --bin-include-dir $(B) -o $@ $<

$(B)/ui.o: rom/src/ui.s rom/src/hw.inc
	$(CA65) -g -I rom/src -o $@ $<

$(B)/data.o: rom/src/data.s
	$(CA65) -g -I rom/src -o $@ $<

$(B)/hirom4.sfc: $(B)/main.o $(B)/ppu.o $(B)/ui.o $(B)/data.o rom/cfg/hirom4.cfg tools/fix_checksum.py
	$(LD65) -C rom/cfg/hirom4.cfg -o $@ -Ln $(B)/labels.txt -m $(B)/hirom4.map $(B)/main.o $(B)/ppu.o $(B)/ui.o $(B)/data.o
	python3 tools/fix_checksum.py $@ 0xFFC0

# testes rapidos (a faixa de 16 kHz do Makefile, 10 s de emulacao)
test: demo
	node --test tests/js/*.test.mjs
	python3 tools/verify_header.py $(B)/hirom4.sfc 0xFFC0
	FRAMES=600 tools/run_mesen.sh $(B)/hirom4.sfc $(B)/out tests/stream_test.lua
	EXPECTED=$(B)/expected_screen.txt tools/run_mesen.sh $(B)/demo.sfc $(B)/out tests/screen_test.lua
	EXPECTED=tests/expected_empty.txt tools/run_mesen.sh $(B)/hirom4.sfc $(B)/out tests/screen_test.lua

# template do site: sem musica (so 1 s de silencio na faixa fixa) + pacote de JS classico em web/dist/site.js
site:
	mkdir -p build/site
	python3 -c "import wave,struct; w=wave.open('build/site/silence.wav','wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(b'\\0'*32000)"
	python3 $(HOME)/.claude/plugins/marketplaces/snes-skillset/plugins/snes-musica/skills/snes-musica/scripts/brr.py enc build/site/silence.wav build/site/silence.brr --rate 16000
	$(MAKE) B=build/site BRR=build/site/silence.brr
	node tools/build_site.mjs build/site/hirom4.sfc build/site/manifest.json

clean:
	rm -rf $(B)
.PHONY: all clean test demo site
