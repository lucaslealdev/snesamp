-- Etapa 9.2: 30 faixas (build/st/many30.sfc, 3 s cada a 32 kHz). A lista mostra 8 linhas e rola com o cursor;
-- L na primeira volta para a ultima; R na ultima volta para a primeira (modo ALL); a faixa 30 toca.
local OUT = os.getenv("OUT") or "."
local L = {}
for line in io.lines(os.getenv("LABELS")) do local a, n = line:match("al (%x+) %.([%w_]+)"); if a then L[n] = tonumber(a, 16) end end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local VR = emu.memType.snesVideoRam
local function row(r) local t = {}; for c = 0, 31 do local v = emu.read(0x1000 + (r * 32 + c) * 2, VR); t[#t + 1] = string.char(v < 96 and v + 32 or v + 64) end; return table.concat(t) end
local f = io.open(OUT .. "/many_test.txt", "w")
local frame, fails = 0, 0
local function check(c, m) if not c then fails = fails + 1 end; f:write((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m .. "\n"); f:flush() end
local pressing = {}
emu.addEventCallback(function() local t = {}; for b, n in pairs(pressing) do if n > 0 then t[b] = true end end; emu.setInput(t, 0, 0) end, emu.eventType.inputPolled)
local function shot(n) local h = io.open(OUT .. "/many_" .. n .. ".png", "wb"); h:write(emu.takeScreenshot()); h:close() end
emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  if frame == 40 then check(r8("ntracks") == 30, "30 faixas na tabela"); check(row(19):find("01. m01") ~= nil and row(26):find("08. m08") ~= nil, "lista mostra 01 a 08") end
  if frame == 40 then pressing.select = 3 end
  if frame == 50 then pressing.select = 3 end                              -- ALL
  if frame > 60 and frame <= 60 + 29 * 6 and (frame - 60) % 6 == 1 then pressing.down = 3 end
  if frame == 250 then
    check(r8("cursor") == 29, "cursor na ultima (" .. r8("cursor") .. ")")
    check(row(26):find("30. m30") ~= nil and row(19):find("23. m23") ~= nil, "lista rolou: linhas 23 a 30 (" .. row(19):sub(3, 12) .. " ... " .. row(26):sub(3, 12) .. ")")
    shot("fim_da_lista")
    pressing.a = 3
  end
  if frame == 300 then check(r8("cur_idx") == 29 and r8("state") == 1, "toca a faixa 30") end
  if frame == 310 then pressing.r = 3 end
  if frame == 360 then check(r8("cur_idx") == 0, "R na ultima volta para a primeira (" .. r8("cur_idx") .. ")") end
  if frame == 370 then pressing.l = 3 end
  if frame == 420 then check(r8("cur_idx") == 29, "L na primeira volta para a ultima (" .. r8("cur_idx") .. ")") end
  if frame > 430 and frame <= 430 + 29 * 6 and (frame - 430) % 6 == 1 then pressing.up = 3 end
  if frame == 640 then check(r8("cursor") == 0 and row(19):find("01. m01") ~= nil, "subindo, a lista volta ao topo"); shot("topo") end
  if frame == 900 then
    check(r16("underruns") == 0 and r8("errs") == 0, "sem subfluxo nem erro: underruns=" .. r16("underruns") .. " errs=" .. r8("errs"))
    f:write(fails == 0 and "PASSOU\n" or "FALHOU\n"); f:close(); emu.stop(fails == 0 and 0 or 1)
  end
end, emu.eventType.endFrame)
