-- Variante do sd2snes com o MSU-1 do proprio Mesen2 (faixas .pcm ao lado da ROM): o som sai e a lista anda ate o fim.
-- Faixas: ver o alvo test-msu do Makefile (3 tons curtos; a tabela da ROM e escrita aqui).
local OUT = os.getenv("OUT") or "."
local L = {}
for line in io.lines(os.getenv("LABELS")) do local a, n = line:match("al (%x+) %.([%w_]+)$"); if a then L[n] = tonumber(a, 16) end end
local function r8(n) return emu.read(0x7E0000 + L[n], emu.memType.snesMemory) end
for i, t in ipairs({ "Um", "Dois", "Tres" }) do for k = 1, #t do emu.write((i - 1) * 64 + k - 1, t:byte(k), emu.memType.snesPrgRom) end end
emu.write(0xDFF5, 3, emu.memType.snesPrgRom)
local frame, seen, last, st = 0, {}, nil, ""
emu.addMemoryCallback(function(a, v) if (a & 0xFFFF) == 0x2004 then last = v; seen[#seen + 1] = v end end, emu.callbackType.write, 0x802004, 0x802004)
emu.addEventCallback(function()
  frame = frame + 1
  if frame == 30 then st = string.format("$2000=%02X", emu.read(0x802000, emu.memType.snesMemory)) end
  if frame ~= 300 then return end
  local ok = table.concat(seen, " ") == "0 1 2" and r8("state") == 0 and r8("no_core") == 0
  local f = io.open(OUT .. "/msu_real.txt", "w"); f:write((ok and "PASSOU" or "FALHOU") .. ": pedidas " .. table.concat(seen, " ") .. ", estado " .. r8("state") .. ", " .. st .. "\n"); f:close()
  emu.stop(ok and 0 or 1)
end, emu.eventType.endFrame)
