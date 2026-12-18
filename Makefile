# SNESAMP - build. Uso: make [BRR=tests/fixtures/musica30s.brr]
ASAR ?= $(HOME)/.local/share/snes-tools/bin/asar
CA65 ?= ca65
LD65 ?= ld65
BRR  ?= tests/fixtures/musica30s_16k.brr
B = build

all: $(B)/hirom4.sfc

$(B)/driver.raw: rom/spc/driver.s
	@mkdir -p $(B)
	$(ASAR) $< $@
$(B)/driver.bin: $(B)/driver.raw
	tail -c +769 $< > $@          # $0300: o asar grava desde o endereco 0

$(B)/stream.bin $(B)/stream.inc: $(BRR) tools/pack_brr.py
	@mkdir -p $(B)
	python3 tools/pack_brr.py $(BRR) $(B)/stream.bin $(B)/stream.inc

$(B)/tiles.bin: tools/gen_screen.py
	python3 tools/gen_screen.py $(B)

$(B)/main.o: rom/src/main.s rom/src/hw.inc $(B)/driver.bin $(B)/stream.bin $(B)/stream.inc
	$(CA65) -g -I rom/src -I $(B) --bin-include-dir $(B) -o $@ $<

$(B)/ppu.o: rom/src/ppu.s rom/src/hw.inc $(B)/tiles.bin
	$(CA65) -g -I rom/src --bin-include-dir $(B) -o $@ $<

$(B)/hirom4.sfc: $(B)/main.o $(B)/ppu.o rom/cfg/hirom4.cfg tools/fix_checksum.py
	$(LD65) -C rom/cfg/hirom4.cfg -o $@ -Ln $(B)/labels.txt -m $(B)/hirom4.map $(B)/main.o $(B)/ppu.o
	python3 tools/fix_checksum.py $@ 0xFFC0

# testes rapidos (a faixa de 16 kHz do Makefile, 10 s de emulacao)
test: all
	python3 tools/verify_header.py $(B)/hirom4.sfc 0xFFC0
	FRAMES=600 tools/run_mesen.sh $(B)/hirom4.sfc $(B)/out tests/stream_test.lua
	tools/run_mesen.sh $(B)/hirom4.sfc $(B)/out tests/screen_test.lua

clean:
	rm -rf $(B)
.PHONY: all clean test
