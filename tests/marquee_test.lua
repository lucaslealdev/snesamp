-- Letreiros (build/play.sfc: faixas "a", "b" e "c - faixa com um titulo bem comprido"):
--  * o titulo da faixa atual (linha 10) rola sempre, mesmo curto ("a  ***  a  ***");
--  * na playlist so o item em foco rola, e so se o titulo passar de 17 colunas; os outros ficam parados;
--  * quando o foco sai, o item volta ao comeco do titulo.
local OUT = os.getenv("OUT") or "."
local VR = emu.memType.snesVideoRam
local function row(r, c0, c1) local t = {}; for c = c0 or 0, c1 or 31 do local v = emu.read(0x1000 + (r * 32 + c) * 2, VR); t[#t + 1] = string.char(v < 96 and v + 32 or v + 64) end; return table.concat(t) end
local f = io.open(OUT .. "/marquee_test.txt", "w")
local frame, fails = 0, 0
local function check(c, m) if not c then fails = fails + 1 end; f:write((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m .. "\n"); f:flush() end
local pressing = {}
emu.addEventCallback(function() local t = {}; for b, n in pairs(pressing) do if n > 0 then t[b] = true end end; emu.setInput(t, 0, 0) end, emu.eventType.inputPolled)
local seen = { top = {}, foc = {}, r17 = {}, r18 = {} }
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end
emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  if frame >= 30 and frame < 300 then seen.top[row(10, 2, 29)] = true end
  if frame == 300 then
    check(count(seen.top) >= 5, "titulo atual (curto) rola sempre: " .. count(seen.top) .. " versoes")
    for k in pairs(seen.top) do f:write("   topo: [" .. k .. "]\n"); break end
    pressing.down = 3
  end
  if frame == 310 then pressing.down = 3 end
  if frame >= 330 and frame < 700 then
    seen.foc[row(21, 6, 22)] = true; seen.r17[row(19, 6, 22)] = true; seen.r18[row(20, 6, 22)] = true
  end
  if frame == 700 then
    check(count(seen.foc) >= 5, "item em foco com titulo longo rola: " .. count(seen.foc) .. " versoes")
    check(count(seen.r17) == 1 and count(seen.r18) == 1, "itens fora de foco ficam parados")
    local n = 0; for k in pairs(seen.foc) do if n < 3 then f:write("   foco: [" .. k .. "]\n") end; n = n + 1 end
    pressing.up = 3
  end
  if frame == 720 then
    check(row(21, 6, 22) == "c - faixa com um ", "item que perdeu o foco volta ao comeco: [" .. row(21, 6, 22) .. "]")
    seen.b = {}
  end
  if frame > 720 and frame < 1000 then seen.b[row(20, 6, 22)] = true end
  if frame == 1000 then
    check(count(seen.b) == 1, "item em foco com titulo curto nao rola")
    f:write(fails == 0 and "PASSOU\n" or "FALHOU\n"); f:close(); emu.stop(fails == 0 and 0 or 1)
  end
end, emu.eventType.endFrame)
