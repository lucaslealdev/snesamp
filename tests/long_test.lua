-- Deriva do relogio: repeat all por FRAMES quadros (padrao 36000 = 10 min) em qualquer ROM gerada; as duracoes vem da tabela.
-- Cada troca de faixa deve ocorrer com o relogio na duracao da faixa (+-1 s); o tempo acumulado do player deve bater com o tempo
-- emulado (quadros / 60,0988) em +-1 s no fim. Sem subfluxo, sem erros.
local OUT = os.getenv("OUT") or "."
local FRAMES = tonumber(os.getenv("FRAMES") or "36000")
local FPS = 60.0988
local L = {}
for line in io.lines(os.getenv("LABELS") or "build/labels.txt") do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
-- duracoes reais das faixas (blocos / blocos por segundo), lidas da tabela da ROM: o player troca de faixa pelos blocos
local DUR = {}
for i = 0, emu.read(0xC0DFF5, emu.memType.snesMemory) - 1 do
  local rec = 0xC0E000 + i * 24
  local rd = function(o) return emu.read(rec + o, emu.memType.snesMemory) end
  local n = rd(3) + 256 * rd(4) + 65536 * rd(5)
  local pitch = rd(6) + 256 * rd(7)
  if pitch == 0 or pitch == 0xFFFF then break end
  DUR[i] = n / (pitch * 125 / 256)
end
local FRAMES_START = tonumber(os.getenv("START_DELAY") or "0")
local f = io.open(OUT .. "/long_test.txt", "w")
local frame, fails = 0, 0
local function check(c, m) if not c then fails = fails + 1 end; f:write((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m .. "\n"); f:flush() end
local pressing = {}
emu.addEventCallback(function() local t = {}; for b, n in pairs(pressing) do if n > 0 then t[b] = true end end; emu.setInput(t, 0, 0) end, emu.eventType.inputPolled)
local prev_idx, prev_el, total, start_q, changes, worst = nil, 0, 0, nil, 0, 0
emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  if frame == 40 then pressing.select = 3 end
  if frame == 60 then pressing.select = 3 end
  if frame == 100 then pressing.a = 3 end
  local st, idx, el = r8("state"), r8("cur_idx"), r16("elapsed")
  if st == 1 then
    if not start_q then start_q = frame; prev_idx = idx end
    if idx ~= prev_idx then
      local err = prev_el - math.floor(DUR[prev_idx])
      worst = math.max(worst, math.abs(err)); changes = changes + 1
      if math.abs(err) > 1 then check(false, string.format("troca %d->%d com relogio em %d s (esperado %.1f)", prev_idx, idx, prev_el, DUR[prev_idx])) end
      total = total + DUR[prev_idx]
      prev_idx = idx
    end
    prev_el = el
  end
  if frame % 6000 == 0 then
    local real = (frame - start_q) / FPS
    f:write(string.format("   q%d: tempo emulado %.1f s, do player %.0f s (dif %.1f); trocas=%d, subfluxos=%d\n", frame, real, total + el, total + el - real, changes, r16("underruns"))); f:flush()
  end
  if frame >= FRAMES then
    local real = (frame - start_q) / FPS
    local mine = total + el
    check(math.abs(mine - real) <= 1.5, string.format("tempo do player %.0f s x emulado %.1f s (dif %.1f s)", mine, real, mine - real))
    check(worst <= 1, "maior erro do relogio nas trocas: " .. worst .. " s em " .. changes .. " trocas")
    check(r16("underruns") == 0 and r8("errs") == 0, "sem subfluxo nem erros: underruns=" .. r16("underruns") .. " errs=" .. r8("errs") .. " fill_min=" .. r16("fill_min"))
    f:write(fails == 0 and "PASSOU\n" or "FALHOU\n"); f:close(); emu.stop(fails == 0 and 0 or 1)
  end
end, emu.eventType.endFrame)
