-- Console real x emulador: a leitura de uma porta da APU no instante em que o outro lado a escreve pode vir errada
-- (bits do valor antigo misturados com os do novo). O Mesen2 nao simula isso; este roteiro injeta a falha:
-- uma leitura feita ate JANELA meios-ciclos do SPC700 (2,048 MHz) depois da escrita devolve (antigo | novo), nos dois
-- sentidos (SPC700 lendo $F4-$F7 e 65816 lendo $2140-$2143). So a 1a leitura depois da escrita e afetada.
-- O transporte tem de continuar integro: nenhum pacote a mais ou a menos (wtotal do driver = blocos enviados),
-- anel igual a ROM, sem subfluxo nem erro de handshake.
-- Env: JANELA (padrao 6 = 3 ciclos do SPC700; a fase entre os dois lacos e fixa no emulador, janela curta acerta pouco), GLITCH_N (1 em N das escritas na janela; padrao 1), GLITCH_DIR, LABELS, OUT
local OUT = os.getenv("OUT") or "."
local GN = tonumber(os.getenv("GLITCH_N") or "1")
local MAXG = tonumber(os.getenv("GLITCH_MAX") or "0")    -- > 0: so as primeiras N leituras erradas do SPC700 (diagnostico)
local AT = tonumber(os.getenv("GLITCH_AT") or "0")       -- > 0: uma unica leitura errada, na N-esima escrita da porta 0 depois do A (diagnostico)
local JANELA = tonumber(os.getenv("JANELA") or "6")
local DIR = tonumber(os.getenv("GLITCH_DIR") or "3")     -- 1 = so o SPC700 le errado, 2 = so o 65816, 3 = os dois
local L = {}
for line in io.lines(os.getenv("LABELS") or "build/labels.txt") do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local function spc(a) return emu.read(a, emu.memType.spcRam) end
local RING, NB = 0x600, 1600
local f = io.open(OUT .. "/portglitch_test.txt", "w")
local frame, fails, nesc = 0, 0, 0
local function check(c, m) if not c then fails = fails + 1 end; f:write((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m .. "\n"); f:flush() end

local rnd = 12345
local function sorteia() rnd = (rnd * 1103515245 + 12345) & 0x7FFFFFFF; return (rnd >> 8) % GN == 0 end
-- cur[p] = valor na porta; mix[p] = valor errado que a proxima leitura devolve (ou nil)
local function lado(bit)
  return { cur = { [0] = 0, 0, 0, 0 }, mix = {}, t = {}, n = 0, bit = bit }
end
local cpu2spc, spc2cpu = lado(1), lado(2)
local function agora() return emu.getState()["spc.cycle"] end
local function escreve(s, p, v)
  local m = s.cur[p] | v
  s.mix[p] = nil
  if AT > 0 then
    if s.bit == 1 and p == 0 and m ~= v and frame >= 60 then
      nesc = nesc + 1
      if nesc == AT then s.mix[p] = m; s.t[p] = false end
    end
    s.cur[p] = v
    return
  end
  if m ~= v and (DIR & s.bit) ~= 0 and sorteia() then s.mix[p] = m; s.t[p] = agora() end
  s.cur[p] = v
end
local function le(s, p)
  local m = s.mix[p]
  if m then
    s.mix[p] = nil
    if s.bit == 1 and MAXG > 0 and s.n >= MAXG then return end
    if not s.t[p] then s.n = s.n + 1; return m end
    if agora() - s.t[p] <= JANELA then s.n = s.n + 1; return m end
  end
end
for _, e in ipairs({ 0x000000, 0x800000 }) do          -- o player acessa as portas com DBR = $80
  emu.addMemoryCallback(function(a, v) escreve(cpu2spc, a & 3, v) end, emu.callbackType.write, e + 0x2140, e + 0x2143)
  emu.addMemoryCallback(function(a, v) return le(spc2cpu, a & 3) end, emu.callbackType.read, e + 0x2140, e + 0x2143)
end
emu.addMemoryCallback(function(a, v) escreve(spc2cpu, a & 3, v) end, emu.callbackType.write, 0xF4, 0xF7, emu.cpuType.spc, emu.memType.spcMemory)
emu.addMemoryCallback(function(a, v) return le(cpu2spc, a & 3) end, emu.callbackType.read, 0xF4, 0xF7, emu.cpuType.spc, emu.memType.spcMemory)

-- os ultimos n blocos recebidos pelo driver batem com os ultimos n enviados da ROM (cabecalho sem END|LOOP)?
-- (o emulador so sincroniza o SPC700 nos acessos as portas: no fim do quadro o driver pode estar 1 bloco atras)
local function anel_ok(n, atraso)
  local wt = spc(0x08) + 256 * spc(0x09)
  local src = r8("src") + 256 * r8("src", 1) - 9 * atraso
  local bank = r8("src", 2)
  local bad, seen = 0, 0
  for k = 1, n do
    if src - 9 * k < 0 or wt - k < 0 then break end      -- nao atravessa o banco nem o RESTART
    local slot = (wt - k) % NB
    for i = 0, 8 do
      local a = spc(RING + slot * 9 + i)
      local b = emu.read((bank << 16) + src - 9 * k + i, emu.memType.snesMemory)
      if i == 0 then a = a & 0xFC; b = b & 0xFC end
      if a ~= b then bad = bad + 1; break end
    end
    seen = seen + 1
  end
  return bad, seen
end
local function confere(quando)
  local wt = spc(0x08) + 256 * spc(0x09)
  local wx = r16("wext")
  local atraso = (wx - wt) & 0xFFFF
  check(atraso <= 1, quando .. ": blocos recebidos pelo driver = enviados (" .. wt .. " / " .. wx .. ")")
  local bad, seen = anel_ok(200, atraso <= 1 and atraso or 0)
  check(bad == 0 and seen > 0, quando .. ": anel igual a ROM (" .. bad .. " blocos diferentes em " .. seen .. ")")
  check(r8("state") == 1 and spc(0x02) == 1, quando .. ": tocando (state=" .. r8("state") .. ", driver=" .. spc(0x02) .. ")")
  check(r16("underruns") == 0 and r8("errs") == 0, quando .. ": subfluxos=" .. r16("underruns") .. " erros de porta=" .. r8("errs"))
  f:write(string.format("       relogio=%d s, envelope da voz 0=%d\n", r16("elapsed"), emu.getState()["spc.dsp.voices[0].envVolume"] or -1))
end

local pressing = {}
emu.addEventCallback(function() local t = {}; for b, n in pairs(pressing) do if n > 0 then t[b] = true end end; emu.setInput(t, 0, 0) end, emu.eventType.inputPolled)
emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  if frame == 60 then pressing.a = 3 end
  if frame == 59 then check(r8("mark") == 0x5A, "driver carregado, laco principal: mark=" .. r8("mark")) end
  if frame == 200 then confere("3 s") end
  if frame == 500 then confere("8 s") end
  if frame == 800 then pressing.l = 3; pressing.r = 3 end      -- linha de diagnostico (L+R), linha 16 do texto
  if frame == 900 then
    confere("15 s")
    local t = {}
    for c = 1, 30 do t[#t + 1] = string.char(r8("textbuf", 16 * 64 + c * 2) + 32) end
    local linha = table.concat(t)
    local e, u, w, x, g = linha:match("^E(%x%x) U(%x%x) R%x%x%x%x W(%x%x%x%x)=(%x%x%x%x) G(%x%x%x%x)$")
    local dif = w and (tonumber(x, 16) - tonumber(w, 16)) & 0xFFFF or 99
    check(e == "00" and u == "00" and dif <= 1, "linha de diagnostico: " .. linha)
    check(g and (tonumber(g, 16) > 0) == (cpu2spc.n > 0), "leituras rejeitadas pelo driver (G) coerentes com as " .. cpu2spc.n .. " injetadas")
    check((cpu2spc.n >= 20 or DIR & 1 == 0 or MAXG > 0 or AT > 0) and (spc2cpu.n >= 20 or DIR & 2 == 0 or AT > 0), "falhas injetadas: " .. cpu2spc.n .. " (SPC700 lendo) e " .. spc2cpu.n .. " (65816 lendo)")
    f:write(fails == 0 and "PASSOU\n" or "FALHOU\n"); f:close(); emu.stop(fails == 0 and 0 or 1)
  end
end, emu.eventType.endFrame)
