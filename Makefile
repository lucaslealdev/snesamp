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

$(B)/main.o: rom/src/main.s rom/src/hw.inc $(B)/driver.bin $(B)/stream.bin $(B)/stream.inc
	$(CA65) -g -I rom/src -I $(B) --bin-include-dir $(B) -o $@ $<

$(B)/hirom4.sfc: $(B)/main.o rom/cfg/hirom4.cfg tools/fix_checksum.py
	$(LD65) -C rom/cfg/hirom4.cfg -o $@ -Ln $(B)/labels.txt -m $(B)/hirom4.map $<
	python3 tools/fix_checksum.py $@ 0xFFC0

clean:
	rm -rf $(B)
.PHONY: all clean
