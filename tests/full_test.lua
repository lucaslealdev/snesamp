-- Uma faixa inteira com a interface: A toca a faixa 0 e roda FRAMES quadros. Sem subfluxo, sem erro, sem quadro atrasado,
-- e o relogio chega a duracao da faixa (com repeat off o player para no fim). Env: FRAMES, LABELS, OUT
local OUT = os.getenv("OUT") or "."
local FRAMES = tonumber(os.getenv("FRAMES") or "12000")
local L = {}
for line in io.lines(os.getenv("LABELS")) do local a, n = line:match("al (%x+) %.([%w_]+)"); if a then L[n] = tonumber(a, 16) end end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local f = io.open(OUT .. "/full_test.txt", "w")
local frame, pressing, waits, lag, maxel, playing_frames = 0, 0, 0, 0, 0, 0
emu.addEventCallback(function() emu.setInput(pressing > 0 and { a = true } or {}, 0, 0) end, emu.eventType.inputPolled)
emu.addMemoryCallback(function() waits = waits + 1 end, emu.callbackType.exec, L.main, L.main)
emu.addEventCallback(function()
  frame = frame + 1
  if pressing > 0 then pressing = pressing - 1 end
  if frame == 60 then pressing = 3 end
  if frame > 100 and r8("state") == 1 then playing_frames = playing_frames + 1; if waits == 0 then lag = lag + 1 end end
  waits = 0
  maxel = math.max(maxel, r16("elapsed"))
  if frame % 3000 == 0 then f:write(string.format("   q%d t=%d s subfluxos=%d atrasados=%d fill_min=%d\n", frame, r16("elapsed"), r16("underruns"), lag, r16("fill_min"))); f:flush() end
  if frame >= FRAMES then
    local dur = emu.read(0xC0E000 + 18, emu.memType.snesMemory) + 256 * emu.read(0xC0E000 + 19, emu.memType.snesMemory)
    local ok = r16("underruns") == 0 and r8("errs") == 0 and lag == 0 and maxel >= dur - 1 and r8("state") == 0
    f:write(string.format("%s: duracao %d s, relogio chegou a %d s, estado final %d, subfluxos %d, erros %d, quadros atrasados %d (de %d tocando), fill_min %d\n",
      ok and "PASSOU" or "FALHOU", dur, maxel, r8("state"), r16("underruns"), r8("errs"), lag, playing_frames, r16("fill_min")))
    f:close(); emu.stop(ok and 0 or 1)
  end
end, emu.eventType.endFrame)
