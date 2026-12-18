-- Custo de CPU do 65816 por quadro com a interface completa (etapa 6.7). Toca a faixa TRACK (padrao 0) e mede, por quadro,
-- a linha em que o laco principal volta ao WAI (o quadro comeca no NMI, linha 225; 262 linhas NTSC) e os quadros atrasados
-- (quadros em que o laco nao voltou ao WAI: o trabalho passou de um quadro). Env: TRACK, FRAMES, LABELS, OUT
local OUT = os.getenv("OUT") or "."
local FRAMES = tonumber(os.getenv("FRAMES") or "900")
local TRACK = tonumber(os.getenv("TRACK") or "0")
local L = {}
for line in io.lines(os.getenv("LABELS")) do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local f = io.open(OUT .. "/cpu_test.txt", "w")
local used, frame, waits, lag = {}, 0, 0, 0
local pressing = {}
emu.addEventCallback(function() local t = {}; for b, n in pairs(pressing) do if n > 0 then t[b] = true end end; emu.setInput(t, 0, 0) end, emu.eventType.inputPolled)
emu.addMemoryCallback(function()
  waits = waits + 1
  if frame < 150 then return end
  used[#used + 1] = (emu.getState()["ppu.scanline"] - 225) % 262
end, emu.callbackType.exec, L.main, L.main)
emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  if frame >= 40 and frame < 40 + 6 * TRACK and (frame - 40) % 6 == 0 then pressing.down = 3 end
  if frame == 50 + 6 * TRACK then pressing.a = 3 end
  if frame >= 150 then
    if waits == 0 then lag = lag + 1 end
  end
  waits = 0
  if frame >= FRAMES then
    table.sort(used)
    local n, sum = #used, 0
    for _, v in ipairs(used) do sum = sum + v end
    f:write(string.format("faixa %d (pitch $%04X): %d quadros, linhas usadas (de 262): media %.1f mediana %d p90 %d max %d => %.3f do quadro (media), %.3f (pior); quadros atrasados %d; subfluxos %d; fill_min %d\n",
      TRACK, emu.read(0xC0E000 + TRACK * 24 + 6, emu.memType.snesMemory) + 256 * emu.read(0xC0E000 + TRACK * 24 + 7, emu.memType.snesMemory),
      n, sum / n, used[n // 2 + 1], used[math.floor(n * 0.9)], used[n], sum / n / 262, used[n] / 262, lag, r16("underruns"), r16("fill_min")))
    f:close(); emu.stop(0)
  end
end, emu.eventType.endFrame)
