-- Etapa 5.6: casos de borda. ROM build/edge.sfc: faixas de 0,3 s (6, 8, 16 kHz), uma marcada "pular" (indice 2), uma de 32 kHz e uma de 4 s a 11 kHz.
--  1) repeat all com faixas curtas: varias fronteiras pendentes na fila (limite de 7), a faixa "pular" nunca toca, sem subfluxo
--  2) botoes aleatorios (semente fixa) por ~50 s: o player nunca trava nem sai do estado valido
--  3) depois do caos, Start + A tocam normalmente; volume 0 zera o MVOL
-- Env: OUT, LABELS
local OUT = os.getenv("OUT") or "."
local L = {}
for line in io.lines(os.getenv("LABELS") or "build/labels.txt") do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local MEM = emu.memType.snesMemory
local function r8(n, i) local a = L[n] or error(n); if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), MEM) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local function env() return emu.getState()["spc.dsp.voices[0].envVolume"] or 0 end
local f = io.open(OUT .. "/edge_test.txt", "w")
local frame, fails = 0, 0
local function check(c, m) if not c then fails = fails + 1 end; f:write((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m .. "\n"); f:flush() end
local pressing = {}
emu.addEventCallback(function()
  local t = {}
  for b, n in pairs(pressing) do if n > 0 then t[b] = true end end
  emu.setInput(t, 0, 0)
end, emu.eventType.inputPolled)
local hist = {}
local function press(...) for _, b in ipairs({ ... }) do pressing[b] = 3; hist[#hist + 1] = frame .. ":" .. b; if #hist > 8 then table.remove(hist, 1) end end end

local seq, last = {}, nil
local visited = {}
local rng = 12345
local function rnd(n) rng = (rng * 1103515245 + 12345) % 2147483648; return (rng >> 8) % n end
local BTN = { "a", "b", "l", "r", "up", "down", "left", "right", "x", "y", "select", "start" }
local bad_state = 0

emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  local st, idx = r8("state"), r8("cur_idx")
  local u = r16("underruns")
  if u ~= (_G.lastu or 0) then _G.lastu = u; f:write(string.format("   SUBFLUXO no quadro %d: state=%d idx=%d mode=%d bq_n=%d need_adv=%d str_done=%d opos=%d cur_opos=%d ord_n=%d; botoes recentes: %s\n", frame, st, idx, r8("mode"), r8("bq_n"), r8("need_adv"), r8("str_done"), r8("opos"), r8("cur_opos"), r8("ord_n"), table.concat(hist, " "))) end
  if st > 2 or idx > 4 or r8("bq_n") > 7 or r8("cursor") > 4 or r8("vol") > 15 or r8("mode") > 4 then bad_state = bad_state + 1; f:write(string.format("   estado invalido no quadro %d: state=%d idx=%d bq_n=%d cursor=%d vol=%d mode=%d\n", frame, st, idx, r8("bq_n"), r8("cursor"), r8("vol"), r8("mode"))) end
  if frame == 60 then press("select") end
  if frame == 80 then press("select") end                                         -- modo 2: todas
  if frame == 100 then press("a") end
  if frame > 160 and frame <= 1900 and st == 1 then
    if idx ~= last then seq[#seq + 1] = idx; last = idx end
  end
  if frame == 1900 then
    local s = table.concat(seq, ",")
    f:write("   sequencia de faixas: " .. s:sub(1, 120) .. (#s > 120 and "..." or "") .. string.format(" (%d trocas)\n", #seq))
    local ok2, expect = true, { [0] = 1, [1] = 3, [3] = 4, [4] = 0 }
    for i = 2, #seq do if expect[seq[i - 1]] ~= seq[i] then ok2 = false end end
    check(#seq >= 12, "muitas trocas seguidas sem parar (" .. #seq .. ")")
    check(ok2, "ordem 0,1,3,4,0,... e a faixa 'pular' (2) nunca toca")
    check(r16("underruns") == 0 and r8("errs") == 0, "sem subfluxo nem erros: underruns=" .. r16("underruns") .. " errs=" .. r8("errs"))
    check(r8("state") == 1, "ainda tocando")
  end
  -- caos: um botao aleatorio a cada ~7 quadros ate o quadro 4900
  if frame > 1950 and frame <= 4900 and frame % 7 == 0 then press(BTN[1 + rnd(#BTN)]) end
  if frame == 5000 then
    check(bad_state == 0, "estado sempre valido durante os botoes aleatorios (" .. bad_state .. " quadros invalidos)")
    check(r8("errs") == 0, "sem erros de handshake: errs=" .. r8("errs"))
    f:write(string.format("   apos o caos: underruns=%d state=%d idx=%d vol=%d mode=%d\n", r16("underruns"), r8("state"), r8("cur_idx"), r8("vol"), r8("mode")))
    _G.fixmode = true
  end
  if _G.fixmode and frame < 5030 and frame % 6 == 0 and r8("mode") ~= 2 then press("select") end
  if frame == 5020 then press("start") end
  if frame == 5030 then check(r8("state") == 0, "Start para depois do caos") end
  if frame == 5040 or frame == 5046 or frame == 5052 or frame == 5058 then press("up") end
  if frame == 5070 then check(r8("cursor") == 0, "cursor no topo") end
  if frame == 5071 then press("a") end
  if frame == 5200 then check(r8("state") == 1 and env() > 1500, "A toca normalmente depois do caos: state=" .. r8("state") .. " env=" .. env()) end
  if frame >= 5201 and frame < 5320 and frame % 8 == 0 then press("y") end
  if frame == 5400 then
    check(r8("vol") == 0, "volume chegou a 0: vol=" .. r8("vol"))
    check(emu.read(0x0C, emu.memType.spcDspRegisters) == 0 and emu.read(0x1C, emu.memType.spcDspRegisters) == 0, "MVOL = 0 no DSP")
    f:write(fails == 0 and "PASSOU\n" or ("FALHOU: " .. fails .. "\n"))
    f:close(); emu.stop(fails == 0 and 0 or 1)
  end
end, emu.eventType.endFrame)
