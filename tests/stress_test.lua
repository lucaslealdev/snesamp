-- Etapa 9.2: casos obrigatorios numa ROM de 8 MB (build/st/big8.sfc): faixa de 20 min a 8 kHz (atravessa $FF -> $41),
-- silencio de 10 s, so grave (40 Hz) e uma de 5 s. Modo ALL.
--  * seek em 0 %, 50 % e 99 % da faixa longa (60 e depois 64 apertos de Right, 10 s cada; cada passo perde ate ~0,5 s no keyframe)
--  * do fim da faixa longa passa sozinha ao silencio e ao grave (troca sem subfluxo)
--  * pausa de 10 s no grave e retomada na mesma posicao
--  * 20 "proxima" (R) seguidos e rapidos
--  * nenhum subfluxo, erro de handshake ou escrita no PPU fora da janela
local OUT = os.getenv("OUT") or "."
local TDIR = (debug.getinfo(1, "S").source or ""):match("^@(.*[/\\])") or "tests/"
local PPU = dofile(TDIR .. "ppu_audit.lua")
PPU.inicia({ simbolos = os.getenv("LABELS") })
local L = {}
for line in io.lines(os.getenv("LABELS")) do local a, n = line:match("al (%x+) %.([%w_]+)"); if a then L[n] = tonumber(a, 16) end end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local function env() return emu.getState()["spc.dsp.voices[0].envVolume"] or 0 end
local f = io.open(OUT .. "/stress_test.txt", "w")
local frame, fails = 0, 0
local function check(c, m) if not c then fails = fails + 1 end; f:write((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m .. "\n"); f:flush() end
local function snap() return string.format("faixa=%d estado=%d t=%d s", r8("cur_idx"), r8("state"), r16("elapsed")) end
local pressing = {}
emu.addEventCallback(function() local t = {}; for b, n in pairs(pressing) do if n > 0 then t[b] = true end end; emu.setInput(t, 0, 0) end, emu.eventType.inputPolled)

-- roteiro como fila de acoes: {tipo, ...}; "press" segura 3 quadros e espera 'gap' quadros; "wait" espera n quadros;
-- "until" espera uma condicao (com limite); "do" roda uma funcao
local plan = {}
local function press(b, n, gap) for _ = 1, n or 1 do plan[#plan + 1] = { "press", b, gap or 8 } end end
local function wait(n) plan[#plan + 1] = { "wait", n } end
local function untilc(fn, lim, what) plan[#plan + 1] = { "until", fn, lim, what } end
local function act(fn) plan[#plan + 1] = { "do", fn } end

wait(40)
press("select", 2, 10)                                         -- modo ALL
press("a")
wait(120)
act(function() check(r8("cur_idx") == 0 and r8("state") == 1 and r16("elapsed") <= 2, "seek 0 %: faixa longa no inicio; " .. snap()) end)
press("right", 60, 8)
wait(30)
act(function() local t = r16("elapsed"); check(t >= 565 and t <= 605, "seek 50 %: ~600 s de 1200, cada +10 s alinha para baixo no keyframe (~0,5 s) (" .. t .. ")"); check(env() > 1000, "tocando no meio") end)
press("right", 64, 8)
wait(30)
act(function() local t = r16("elapsed"); check(t >= 1175 and t <= 1199 and r8("cur_idx") == 0, "seek 99 %: ~1190 s (" .. t .. "); " .. snap()) end)
untilc(function() return r8("cur_idx") == 1 end, 60 * 40, "troca da faixa longa para o silencio")
act(function() check(r8("state") == 1, "do fim da faixa longa para o silencio sem parar: " .. snap()) end)
untilc(function() return r8("cur_idx") == 2 end, 60 * 15, "troca do silencio para o grave")
wait(120)
act(function() check(r8("state") == 1 and env() > 1000, "grave tocando: " .. snap()); _G.tp = r16("elapsed") end)
press("b")
wait(600)                                                      -- 10 s pausado
act(function() check(r8("state") == 2 and r16("elapsed") == _G.tp, "pausado 10 s, relogio parado em " .. _G.tp .. " s") end)
press("b")
wait(60)
act(function() local t = r16("elapsed"); check(r8("state") == 1 and t >= _G.tp - 1 and t <= _G.tp + 2, "retomou perto de " .. _G.tp .. " s (" .. t .. ")") end)
act(function() _G.i0 = r8("cur_idx") end)
press("r", 20, 6)                                              -- 20 proximas seguidas (6 quadros cada)
wait(90)
act(function()
  check(r8("cur_idx") == (_G.i0 + 20) % 4 and r8("state") == 1, "20 proximas: faixa " .. _G.i0 .. " -> " .. r8("cur_idx") .. " (esperado " .. (_G.i0 + 20) % 4 .. ")")
  check(env() > 1000 or r8("cur_idx") == 1, "tocando depois das 20 trocas (env " .. env() .. ")")
end)
press("left")                                                  -- seek para tras no comeco: fica em 0
wait(60)
act(function() check(r16("elapsed") <= 2 and r8("state") == 1, "Left perto de 0 s fica no comeco: " .. snap()) end)
wait(60)
act(function()
  check(r16("underruns") == 0 and r8("errs") == 0, "sem subfluxo nem erro: underruns=" .. r16("underruns") .. " errs=" .. r8("errs") .. " fill_min=" .. r16("fill_min"))
  local txt, e, n = PPU.relatorio(); f:write(txt .. "\n"); check(e == 0, "escritas no PPU fora da janela: " .. e .. " de " .. n)
end)

local step, cnt, started = 1, 0, false
emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  local a = plan[step]
  if not a then f:write(fails == 0 and "PASSOU\n" or ("FALHOU: " .. fails .. "\n")); f:close(); emu.stop(fails == 0 and 0 or 1); return end
  if a[1] == "press" then
    if not started then pressing[a[2]] = 3; cnt = 0; started = true end
    cnt = cnt + 1
    if cnt >= 3 + a[3] then step = step + 1; started = false end
  elseif a[1] == "wait" then
    cnt = cnt + 1
    if cnt >= a[2] then step = step + 1; cnt = 0 end
  elseif a[1] == "until" then
    cnt = cnt + 1
    if a[2]() then step = step + 1; cnt = 0
    elseif cnt >= a[3] then check(false, "tempo esgotado: " .. a[4] .. "; " .. snap()); step = step + 1; cnt = 0 end
  else
    a[2](); step = step + 1; cnt = 0
  end
end, emu.eventType.endFrame)
