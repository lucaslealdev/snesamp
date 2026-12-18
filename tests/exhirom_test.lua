-- Etapa 7: ROM ExHiROM de 8 MB (build/ex8/ex8.sfc). A faixa 3 (30 s a 16 kHz) comeca no banco $FF e continua no $41.
--  * boot (vetor de reset no banco $40 -> trampolim -> codigo em $C0), Mesen detecta 8 MB;
--  * a faixa 3 toca atravessando $FF -> $41 sem subfluxo; o anel da ARAM tem os blocos certos (dump para tools/check_ring.py);
--  * seek para depois da fronteira (set_src com volta de banco) e para antes dela.
local OUT = os.getenv("OUT") or "."
local L = {}
for line in io.lines(os.getenv("LABELS")) do local a, n = line:match("al (%x+) %.([%w_]+)"); if a then L[n] = tonumber(a, 16) end end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local function env() return emu.getState()["spc.dsp.voices[0].envVolume"] or 0 end
local function dump(name)
  local o = io.open(OUT .. "/" .. name, "wb"); local t = {}
  for a = 0, 0xFFFF do t[#t + 1] = string.char(emu.read(a, emu.memType.spcRam)) end
  o:write(table.concat(t)); o:close()
end
local f = io.open(OUT .. "/exhirom_test.txt", "w")
local frame, fails = 0, 0
local function check(c, m) if not c then fails = fails + 1 end; f:write((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m .. "\n"); f:flush() end
local pressing = {}
emu.addEventCallback(function() local t = {}; for b, n in pairs(pressing) do if n > 0 then t[b] = true end end; emu.setInput(t, 0, 0) end, emu.eventType.inputPolled)
local function press(b) pressing[b] = 3 end
local bank_seen = {}
emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  if r8("state") == 1 then bank_seen[r8("src", 2)] = true end
  if frame == 40 then
    check(r8("mark") == 0x5A and r8("ntracks") == 3, "boot pelo trampolim do banco $40: mark=" .. r8("mark") .. " faixas=" .. r8("ntracks"))
    local st = emu.getState()
    f:write("   cabecalho lido pelo emulador: rom de " .. tostring(emu.getRomInfo and emu.getRomInfo().name or "?") .. "\n")
  end
  if frame == 50 then press("down") end
  if frame == 60 then press("down") end
  if frame == 70 then press("a") end
  if frame == 400 then
    check(r8("cur_idx") == 2 and r8("state") == 1 and env() > 1500, "faixa 3 tocando: t=" .. r16("elapsed") .. " s")
    check(bank_seen[0xFF] and bank_seen[0x41], "o ponteiro de leitura passou de $FF para $41")
    check(not bank_seen[0x40] and not bank_seen[0x00], "nunca leu o banco $40 nem $00")
    dump("aram_cruzou.bin")
    local rom = function(a) return emu.read(a, emu.memType.snesMemory) end
    local rec = 0xC0E000 + 2 * 24
    local sa = rom(rec + 8) + 256 * rom(rec + 9) + 65536 * rom(rec + 10)
    local i, ok = r16("sp_i"), true
    for k = 0, 7 do if r8("spec_bars", k) ~= rom(sa + 8 * i + k) then ok = false end end
    check(sa >= 0x410000 and ok, string.format("espectro lido da 2a metade ($%06X, quadro %d) confere com a ROM", sa, i))
    press("left")
  end
  if frame == 470 then check(r8("state") == 1 and r16("elapsed") <= 1, "Left: volta ao inicio da faixa (antes da fronteira), t=" .. r16("elapsed") .. " s") end
  if frame == 480 then press("right") end
  if frame == 560 then
    check(r8("state") == 1 and r16("elapsed") >= 10 and r16("elapsed") <= 13, "Right: seek de +10 s para depois da fronteira (t=" .. r16("elapsed") .. " s)")
    check(r8("src", 2) >= 0x41 and r8("src", 2) <= 0x42, string.format("set_src calculou um banco da 2a metade: $%02X", r8("src", 2)))
    dump("aram_seek.bin")
  end
  if frame == 900 then
    check(r16("underruns") == 0 and r8("errs") == 0, "sem subfluxo nem erro: underruns=" .. r16("underruns") .. " errs=" .. r8("errs"))
    f:write(fails == 0 and "PASSOU\n" or "FALHOU\n"); f:close(); emu.stop(fails == 0 and 0 or 1)
  end
end, emu.eventType.endFrame)
