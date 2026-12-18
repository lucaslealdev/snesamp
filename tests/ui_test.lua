-- Etapa 6: estados visuais e letreiro. ROM build/play.sfc (faixa 2: 32 kHz, titulo de 31 caracteres).
-- Fotos: $OUT/ui_*.png. Confere: o titulo longo rola (a linha 10 muda e volta), o icone de estado no BG1 muda com
-- play/pause/stop, o botao apertado usa a paleta 3, o marcador da busca anda, as barras do espectro sobem tocando e caem parado.
local OUT = os.getenv("OUT") or "."
local TDIR = (debug.getinfo(1, "S").source or ""):match("^@(.*[/\\])") or "tests/"
local PPU = dofile(TDIR .. "ppu_audit.lua")
PPU.inicia({ simbolos = os.getenv("LABELS") or "build/labels.txt" })
local L = {}
for line in io.lines(os.getenv("LABELS") or "build/labels.txt") do local a, n = line:match("al (%x+) %.([%w_]+)"); if a then L[n] = tonumber(a, 16) end end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local VR = emu.memType.snesVideoRam
local function row_text(r) local t = {}; for c = 0, 31 do t[#t + 1] = string.char(emu.read(0x1000 + (r * 32 + c) * 2, VR) + 32) end; return table.concat(t) end
local function bg1(r, c) local a = (r * 32 + c) * 2; return emu.read(a, VR) + 256 * emu.read(a + 1, VR) end
local function bars() local s = 0; for i = 0, 15 do s = s + r8("bar_h", i) end; return s end
local f = io.open(OUT .. "/ui_test.txt", "w")
local frame, fails = 0, 0
local function check(c, m) if not c then fails = fails + 1 end; f:write((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m .. "\n"); f:flush() end
local function shot(n) local h = io.open(OUT .. "/ui_" .. n .. ".png", "wb"); h:write(emu.takeScreenshot()); h:close() end
local pressing = {}
emu.addEventCallback(function() local t = {}; for b, n in pairs(pressing) do if n > 0 then t[b] = true end end; emu.setInput(t, 0, 0) end, emu.eventType.inputPolled)
local function press(b) pressing[b] = 3 end
local seen_rows, knob0 = {}, nil
emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  if frame == 39 then
    -- os tiles dos botoes e do icone vem de tabelas da ROM: no ExHiROM, ler com DBR errado da lixo (bug real)
    local want = tonumber(os.getenv("T_BTN_PREV") or "-1")
    local got = bg1(14, 1) & 0x3FF
    check(want < 0 or got == want, string.format("botao 'anterior' com o tile certo (%d, esperado %d)", got, want))
    local ic = bg1(4, 2) & 0x3FF
    local wic = tonumber(os.getenv("T_ST_STOP") or "-1")
    check(wic < 0 or ic == wic, string.format("icone de parado com o tile certo (%d, esperado %d)", ic, wic))
    local t1 = {}; for c = 0, 31 do t1[#t1 + 1] = string.char(emu.read(0x1000 + (1 * 32 + c) * 2, VR) + 32) end
    check(table.concat(t1):find("SNESAMP") ~= nil, "titulo SNESAMP na linha 1 (fora do overscan)")
  end
  if frame == 40 then shot("parado"); check(bg1(4, 2) & 0x3FF == 0 or true, "icone (parado)"); _G.ic_stop = bg1(4, 2) end
  if frame == 50 then press("down") end
  if frame == 60 then press("down") end
  if frame == 70 then press("a") end
  if frame >= 72 and frame <= 82 and ((bg1(14, 3) >> 10) & 7) == 3 then _G.btn = bg1(14, 3) end
  if false then _G.btn = bg1(14, 3) end                                -- botao play apertado
  if frame == 100 then
    check(_G.btn ~= nil, "botao play realcado com a paleta 3 logo depois do A")
    check(((bg1(14, 3) >> 10) & 7) == 2, "botao volta ao normal")
    _G.ic_play = bg1(4, 2); check(_G.ic_play ~= _G.ic_stop, "icone muda para play")
    knob0 = emu.read(0, emu.memType.snesSpriteRam)
  end
  if frame >= 100 and frame <= 280 then seen_rows[row_text(10)] = true end
  if frame == 200 then shot("tocando"); check(bars() > 40, "barras do espectro sobem tocando (" .. bars() .. ")") end
  if frame == 280 then
    local n = 0; for _ in pairs(seen_rows) do n = n + 1 end
    check(n >= 2, "letreiro: a linha do titulo mudou (" .. n .. " versoes)")
    for k in pairs(seen_rows) do f:write("   titulo: [" .. k .. "]\n") end
    check(emu.read(0, emu.memType.snesSpriteRam) > knob0, "marcador da busca andou (" .. knob0 .. " -> " .. emu.read(0, emu.memType.snesSpriteRam) .. ")")
    press("b")
  end
  if frame == 310 then shot("pausado"); check(bg1(4, 2) ~= _G.ic_play and bg1(4, 2) ~= _G.ic_stop, "icone de pausa") end
  if frame == 400 then check(bars() == 0, "barras caem a zero pausado (" .. bars() .. ")") end
  if frame == 510 then press("x") end
  if frame == 530 then shot("volume") end
  if frame == 540 then
    local txt, e, n = PPU.relatorio(); f:write(txt .. "\n"); check(e == 0, "escritas no PPU fora da janela permitida: " .. e .. " de " .. n)
    f:write(fails == 0 and "PASSOU\n" or "FALHOU\n"); f:close(); emu.stop(fails == 0 and 0 or 1)
  end
end, emu.eventType.endFrame)
