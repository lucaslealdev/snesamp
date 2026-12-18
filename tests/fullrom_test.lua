-- Etapa 9.2: ROM de 4 MB cheia (build/st/full4.sfc: digitando + musica30s a 32 kHz, ~99,8 % da area de dados).
-- Toca a ultima faixa (seus dados terminam no fim do banco $FF), pula para perto do fim e deixa acabar: o player para
-- (repeat off) sem subfluxo nem erro.
local OUT = os.getenv("OUT") or "."
local L = {}
for line in io.lines(os.getenv("LABELS")) do local a, n = line:match("al (%x+) %.([%w_]+)"); if a then L[n] = tonumber(a, 16) end end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local f = io.open(OUT .. "/fullrom_test.txt", "w")
local frame, fails, maxbank = 0, 0, 0
local function check(c, m) if not c then fails = fails + 1 end; f:write((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m .. "\n"); f:flush() end
local pressing = {}
emu.addEventCallback(function() local t = {}; for b, n in pairs(pressing) do if n > 0 then t[b] = true end end; emu.setInput(t, 0, 0) end, emu.eventType.inputPolled)
emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  if r8("state") == 1 then maxbank = math.max(maxbank, r8("src", 2)) end
  if frame == 40 then pressing.down = 3 end
  if frame == 50 then pressing.a = 3 end
  if frame == 120 then pressing.right = 3 end
  if frame == 130 then pressing.right = 3 end
  if frame == 200 then check(r8("cur_idx") == 1 and r8("state") == 1 and r16("elapsed") >= 19, "ultima faixa tocando perto do fim (t=" .. r16("elapsed") .. " s)") end
  if frame == 1000 then
    check(r8("state") == 0, "acabou e parou (repeat off)")
    check(maxbank == 0xFF, string.format("leu ate o banco $%02X (o ultimo da ROM)", maxbank))
    check(r16("underruns") == 0 and r8("errs") == 0, "sem subfluxo nem erro: underruns=" .. r16("underruns") .. " errs=" .. r8("errs"))
    f:write(fails == 0 and "PASSOU\n" or "FALHOU\n"); f:close(); emu.stop(fails == 0 and 0 or 1)
  end
end, emu.eventType.endFrame)
