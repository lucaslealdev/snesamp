-- Etapa 5: controles do player (play, pause, seek, proxima/anterior, volume, modos) e troca de faixa sem silencio.
-- Roteiro por quadro; cada passo aperta botoes e/ou confere variaveis do 65816 e o estado do DSP.
-- Env: OUT, LABELS. Saida: $OUT/player_test.txt
local OUT = os.getenv("OUT") or "."
local TDIR = (debug.getinfo(1, "S").source or ""):match("^@(.*[/\\])") or "tests/"
local PPU = dofile(TDIR .. "ppu_audit.lua")
PPU.inicia({ simbolos = os.getenv("LABELS") or "build/labels.txt" })
local L = {}
for line in io.lines(os.getenv("LABELS") or "build/labels.txt") do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local MEM = emu.memType.snesMemory
local function addr(n, i) local a = L[n] or error("rotulo " .. n); if a < 0x2000 then a = 0x7E0000 + a end; return a + (i or 0) end
local function r8(n, i) return emu.read(addr(n, i), MEM) end
local function r16(n, i) return r8(n, i) + 256 * r8(n, (i or 0) + 1) end
local function dspreg(r) return emu.read(r, emu.memType.spcDspRegisters) end
local function env() return emu.getState()["spc.dsp.voices[0].envVolume"] or 0 end
local f = io.open(OUT .. "/player_test.txt", "w")
local frame, held, fails = 0, {}, 0
local function log(s) f:write(s, "\n"); f:flush() end
local function check(cond, msg)
  if not cond then fails = fails + 1 end
  log((cond and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. msg)
end
local ST = { [0] = "STOP", "PLAY", "PAUSE" }
local function snap() return string.format("state=%s idx=%d t=%ds cursor=%d vol=%d mode=%d", ST[r8("state")] or "?", r8("cur_idx"), r16("elapsed"), r8("cursor"), r8("vol"), r8("mode")) end

-- botoes seguram 3 quadros
local pressing = {}
emu.addEventCallback(function()
  local t = {}
  for b, n in pairs(pressing) do if n > 0 then t[b] = true end end
  emu.setInput(t, 0, 0)
end, emu.eventType.inputPolled)
local quiet_until = 0
local function press(...) for _, b in ipairs({ ... }) do pressing[b] = 3 end; quiet_until = frame + 25 end   -- reiniciar o fluxo leva ~0,1 s de silencio (pre-carga)

-- o DSP ficou mudo (envelope 0) em algum momento entre dois quadros?
local silent_frames, track_silence = 0, false
local steps = {}
local function at(q, fn) steps[#steps + 1] = { q = q, fn = fn } end
local last_idx, idx_changes = nil, {}
local pitch_at_change = {}

-- ---------------------------------------------------------------- roteiro (NTSC ~60,1 quadros/s)
at(60, function() check(r8("mark") == 0x5A and r8("ntracks") == 3, "boot: laco principal e 3 faixas (mark=" .. r8("mark") .. " ntracks=" .. r8("ntracks") .. "); " .. snap()); check(r8("state") == 0, "parado ao ligar (nao toca sozinho)") end)
at(70, function() press("a") end)                                                      -- toca a faixa do cursor (0)
at(150, function() check(r8("state") == 1 and r8("cur_idx") == 0, "A toca a faixa 0: " .. snap()); check(env() > 1500, "DSP tocando (envelope " .. env() .. ")") end)
at(340, function() local t = r16("elapsed"); check(t >= 3 and t <= 5, "relogio ~4 s apos 5 s de quadros: " .. snap()) end)
at(335, function()
  -- espectro: o quadro em spec_bars e o que a ROM guarda no indice sp_i ~ tempo * 30
  local idx = r8("cur_idx")
  local rec = 0xC0E000 + idx * 24
  local function rom(a) return emu.read(a, MEM) end
  local saddr = rom(rec + 8) + 256 * rom(rec + 9) + 65536 * rom(rec + 10)
  local nfr = rom(rec + 11) + 256 * rom(rec + 12)
  local i = r16("sp_i")
  local t = r16("elapsed")
  check(nfr > 0 and i >= t * 30 and i <= t * 30 + 30, string.format("indice do espectro %d ~ %d s * 30 (%d quadros na faixa)", i, t, nfr))
  local ok = true
  local got = {}
  for k = 0, 7 do local v = r8("spec_bars", k); got[#got + 1] = string.format("%02X", v); if v ~= rom(saddr + 8 * i + k) then ok = false end end
  check(ok, "spec_bars == bytes da ROM no quadro " .. i .. " (" .. table.concat(got, " ") .. ")")
  local any = false; for k = 0, 7 do if r8("spec_bars", k) ~= 0 then any = true end end
  check(any, "espectro nao e todo zero com a musica tocando")
end)
at(341, function() press("down") end)
at(200, function() local png = io.open(OUT .. "/shot200.png", "wb"); png:write(emu.takeScreenshot()); png:close() end)
at(345, function() local png = io.open(OUT .. "/player_playing.png", "wb"); png:write(emu.takeScreenshot()); png:close() end)
at(350, function() check(r8("cursor") == 1, "Down move o cursor: " .. snap()) end)
at(351, function() press("up") end)
at(360, function() check(r8("cursor") == 0, "Up volta o cursor") end)
-- pause / retomada
at(380, function() press("b") end)
at(420, function() check(r8("state") == 2, "B pausa: " .. snap()); check(env() == 0, "DSP mudo na pausa (envelope " .. env() .. ")"); _G.paused_t = r16("elapsed") end)
at(500, function() check(r16("elapsed") == _G.paused_t, "relogio parado durante a pausa (" .. r16("elapsed") .. " s)") end)
at(501, function() press("b") end)
at(580, function() check(r8("state") == 1 and env() > 1500, "B retoma: " .. snap()); local t = r16("elapsed"); check(t >= _G.paused_t - 1 and t <= _G.paused_t + 2, "retomada perto da posicao pausada (" .. _G.paused_t .. " -> " .. t .. ")") end)
-- seek
at(600, function() _G.before = r16("elapsed"); press("right") end)
at(680, function() local t = r16("elapsed"); check(t >= _G.before + 8 and t <= _G.before + 13, "Right: +10 s (" .. _G.before .. " -> " .. t .. "); " .. snap()); check(env() > 1500, "tocando depois do seek") end)
at(681, function() _G.before = r16("elapsed"); press("left") end)
at(760, function() local t = r16("elapsed"); check(t >= _G.before - 12 and t <= _G.before - 8, "Left: -10 s (" .. _G.before .. " -> " .. t .. ")") end)
-- volume
at(770, function() press("x") end)
at(780, function() check(r8("vol") == 13, "X sobe o volume: " .. snap()); check(dspreg(0x0C) == 13 * 8 + 6, "MVOL no DSP = " .. dspreg(0x0C)) end)
at(781, function() press("y") end)
at(790, function() press("y") end)
at(800, function() check(r8("vol") == 11, "Y baixa o volume: " .. snap()) end)
-- proxima / anterior (R / L): a faixa 1 tem pitch $0400
at(810, function() press("r") end)
at(900, function()
  check(r8("cur_idx") == 1 and r8("state") == 1, "R toca a proxima: " .. snap())
  check(dspreg(0x02) + 256 * dspreg(0x03) == 0x400, string.format("pitch do DSP = $%04X (faixa 1 = $0400)", dspreg(0x02) + 256 * dspreg(0x03)))
end)
at(901, function() press("l") end)
at(1000, function() check(r8("cur_idx") == 0, "L volta: " .. snap()); check(dspreg(0x02) + 256 * dspreg(0x03) == 0x800, "pitch volta a $0800") end)
-- Start para; B toca o cursor
at(1010, function() press("start") end)
at(1060, function() check(r8("state") == 0 and r16("elapsed") == 0, "Start para e zera: " .. snap()); check(env() == 0, "DSP mudo parado") end)
-- fim da playlist (repeat off): toca faixa 1 (5 s a 8 kHz) -> faixa 2 (5 s a 32 kHz) -> para, sem silencio nas fronteiras
at(1070, function() press("down") end)
at(1080, function() press("a") end)                                                    -- cursor = 1
at(1120, function() check(r8("cur_idx") == 1 and r8("state") == 1, "A toca a faixa 1: " .. snap()); last_idx = 1; _G.track_watch = true end)
at(1500, function()
  check(r8("cur_idx") == 2 and r8("state") == 1, "passou da faixa 1 para a 2 sozinho: " .. snap())
  check(dspreg(0x02) + 256 * dspreg(0x03) == 0x1000, string.format("pitch trocado no limite: $%04X", dspreg(0x02) + 256 * dspreg(0x03)))
end)
at(1780, function() check(r8("state") == 0, "fim da playlist: STOP (repeat off): " .. snap()); check(r16("underruns") == 0 and r8("errs") == 0, "sem subfluxo/erros: underruns=" .. r16("underruns") .. " errs=" .. r8("errs")); _G.track_watch = false end)
-- modos: Select cicla off -> uma -> todas -> aleatorio -> aleatorio+todas
at(1800, function() press("select") end)
at(1810, function() check(r8("mode") == 1, "Select: modo 1 (uma): " .. snap()) end)
at(1811, function() press("select") end)
at(1820, function() check(r8("mode") == 2, "Select: modo 2 (todas)") end)
at(1830, function() press("down") end)                                                 -- cursor = 2
at(1840, function() press("a") end)
at(1900, function() check(r8("cur_idx") == 2, "toca a faixa 2 em modo 'todas': " .. snap()) end)
at(2500, function() check(r8("cur_idx") == 0 and r8("state") == 1, "repeat all: depois da ultima volta a faixa 0 sem parar: " .. snap()) end)
at(2501, function() press("select") end)
at(2520, function()
  check(r8("mode") == 3, "Select: modo 3 (aleatorio)")
  local o = {}; for i = 0, 2 do o[#o + 1] = r8("order", i) end
  log("   ordem aleatoria: " .. table.concat(o, ","))
  local seen = {}; for _, v in ipairs(o) do seen[v] = true end
  check(seen[0] and seen[1] and seen[2] and o[1] == r8("cur_idx"), "ordem e uma permutacao com a faixa atual primeiro")
  check(table.concat(o, ",") == os.getenv("SHUF_EXPECT"), "ordem == referencia Python (" .. tostring(os.getenv("SHUF_EXPECT")) .. ")")
  _G.order1 = table.concat(o, ",")
end)
at(2521, function() press("select") end)
at(2540, function() check(r8("mode") == 4, "modo 4 (aleatorio+todas)") end)
at(2541, function() press("select") end)
at(2560, function() check(r8("mode") == 0, "Select volta ao modo 0: " .. snap()) end)
at(2600, function() check(r16("underruns") == 0 and r8("errs") == 0, "sem subfluxo/erros no fim: underruns=" .. r16("underruns") .. " errs=" .. r8("errs") .. " fill_min=" .. r16("fill_min")) end)

-- aleatorio com a faixa 2 tocando: ordem esperada vem do Python (tools/shuffle_ref.py); R segue a ordem
at(2610, function() press("a") end)
at(2650, function() check(r8("cur_idx") == 2 and r8("state") == 1, "toca a faixa 2: " .. snap()) end)
at(2651, function() press("select") end)
at(2670, function() press("select") end)
at(2690, function() press("select") end)
at(2710, function()
  check(r8("mode") == 3, "modo 3 de novo: " .. snap())
  local o = {}; for i = 0, 2 do o[#o + 1] = r8("order", i) end
  check(table.concat(o, ",") == os.getenv("SHUF_EXPECT2"), "ordem com a faixa 2 atual == Python (" .. table.concat(o, ",") .. " x " .. tostring(os.getenv("SHUF_EXPECT2")) .. ")")
end)
at(2711, function() press("r") end)
at(2760, function() local o1 = r8("order", 1); check(r8("cur_idx") == o1, "R no aleatorio vai para order[1]=" .. o1 .. ": " .. snap()) end)
at(2761, function() press("start") end)
at(2800, function() check(r8("state") == 0, "parado") end)

local total = steps[#steps].q + 5
emu.addEventCallback(function()
  frame = frame + 1
  if not _G.boot_q and r8("mark") == 0x5A then _G.boot_q = frame; log("   laco principal alcancado no quadro " .. frame) end
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  -- vigia de silencio: com o DSP tocando (estado PLAY) o envelope nao pode cair a zero
  if r8("state") == 1 and frame > 130 and frame > quiet_until then
    if env() < 1000 then silent_frames = silent_frames + 1; log(string.format("   silencio no quadro %d: env=%d %s", frame, env(), snap())) end
  end
  for _, s in ipairs(steps) do if s.q == frame then local ok, e = pcall(s.fn); if not ok then check(false, "erro no passo: " .. tostring(e)) end end end
  if frame >= total then
    local txt, e, n = PPU.relatorio(); log(txt); check(e == 0, "escritas no PPU fora da janela permitida: " .. e .. " de " .. n)
    check(silent_frames == 0, "nenhum quadro mudo durante PLAY (fronteiras e seeks incluidos): " .. silent_frames)
    log(fails == 0 and "PASSOU" or ("FALHOU: " .. fails .. " verificacoes"))
    f:close(); emu.stop(fails == 0 and 0 or 1)
  end
end, emu.eventType.endFrame)
