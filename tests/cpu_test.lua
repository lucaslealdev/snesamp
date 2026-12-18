-- Etapa 1.9: uso de CPU do 65816 por quadro. Mede a linha em que o laco principal volta ao WAI
-- (o quadro comeca no NMI, linha 225; 262 linhas NTSC). Env: FRAMES, LABELS
local OUT = os.getenv("OUT") or "."
local FRAMES = tonumber(os.getenv("FRAMES") or "1800")
local L = {}
for line in io.lines(os.getenv("LABELS")) do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local f = io.open(OUT .. "/cpu_test.txt", "w")
local used, frame, key = {}, 0, nil
local function scan()
  local st = emu.getState()
  if not key then
    for k in pairs(st) do if tostring(k):lower():match("scanline$") and tostring(k):lower():match("ppu") then key = k end end
    f:write("chave de linha: " .. tostring(key) .. "\n")
  end
  return st[key]
end
-- o WAI e a 1a instrucao de 'main'
emu.addMemoryCallback(function()
  if frame < 120 then return end
  local ln = scan()
  if ln then used[#used + 1] = (ln - 225) % 262 end
end, emu.callbackType.exec, L.main, L.main)
emu.addEventCallback(function()
  frame = frame + 1
  if frame >= FRAMES then
    table.sort(used)
    local n = #used
    local sum = 0; for _, v in ipairs(used) do sum = sum + v end
    f:write(string.format("quadros medidos=%d linhas usadas (de 262): media %.1f mediana %d p90 %d max %d => %.3f quadro de CPU (media), %.3f (pior)\n",
      n, sum / n, used[n // 2 + 1], used[math.floor(n * 0.9)], used[n], sum / n / 262, used[n] / 262))
    f:close(); emu.stop(0)
  end
end, emu.eventType.endFrame)
