-- Variante do sd2snes (build/msu64.sfc). Este roteiro faz o papel do firmware (src/snesamp.c do sd2snes): escreve as tabelas,
-- responde nos registradores do MSU-1 e atualiza o bloco vivo. Env: CASE (ver CASES), OUT, LABELS=build/labels_msu.txt.
local OUT, CASE = os.getenv("OUT") or ".", os.getenv("CASE") or "geral"
local TDIR = (debug.getinfo(1, "S").source or ""):match("^@(.*[/\\])") or "tests/"
local PPU = dofile(TDIR .. "ppu_audit.lua")
PPU.inicia({ simbolos = os.getenv("LABELS") })
local L = {}
for line in io.lines(os.getenv("LABELS")) do local a, n = line:match("al (%x+) %.([%w_]+)$"); if a then L[n] = tonumber(a, 16) end end
local function r8(n, i) return emu.read(0x7E0000 + L[n] + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local ROM, VR = emu.memType.snesPrgRom, emu.memType.snesVideoRam
local function rom(a, v) emu.write(a, v & 255, ROM) end
local function rom16(a, v) rom(a, v); rom(a + 1, v >> 8) end
local f = io.open(OUT .. "/msu_" .. CASE .. ".txt", "w")
local frame, fails = 0, 0
local function log(m) f:write(m .. "\n"); f:flush() end
local function check(c, m) if not c then fails = fails + 1 end; log((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m) end
local function row(r) local t = {}; for c = 0, 31 do local k = emu.read(0x1000 + (r * 32 + c) * 2, VR); t[#t + 1] = string.char(k < 96 and k + 32 or k + 64) end; return (table.concat(t):gsub("%s+$", "")) end
local function shot(n) local h = io.open(OUT .. "/msu_" .. n .. ".png", "wb"); h:write(emu.takeScreenshot()); h:close() end

-- ---------------------------------------------------------------- firmware
local fw = { titles = {}, first = 0, more = 0, open = 5, id = "S-MSU1", rate = 44100 }
local reg, trk = {}, nil
local plays, seeks, ctrl, vols = {}, {}, {}, {}      -- historico
local busy, playing, rep, err, ended, pos, seq, loops = 0, false, false, false, false, 0, 0, 0
local pend_ctrl, lag, max_wait = nil, 1, 0
local function tables()
  for i, t in ipairs(fw.titles) do
    local a = (i - 1) * 64
    for k = 1, math.min(#t.name, 63) do rom(a + k - 1, t.name:byte(k)) end
    rom16(0xE000 + 2 * (i - 1), t.dur or 0)
  end
  rom(0xDFF5, #fw.titles); rom(0xDFF8, fw.first); rom16(0xDFF9, fw.more)
end
emu.addMemoryCallback(function(a, v)
  a = a & 0xFFFF
  if a == 0x2000 then return (busy > 0 and 0x40 or 0) | (rep and 0x20 or 0) | (playing and 0x10 or 0) | (err and 8 or 0) | 1 end
  if a == 0x2001 then return 0 end
  return fw.id:byte(a - 0x2001) or 0
end, emu.callbackType.read, 0x802000, 0x802007)
emu.addMemoryCallback(function(a, v)
  a = a & 0xFFFF; reg[a] = v
  if a == 0x2005 then
    trk = reg[0x2004] + 256 * v
    pos = (reg[0x2000] + 256 * reg[0x2001] + 65536 * reg[0x2002]) * 60
    plays[#plays + 1] = trk; seeks[#seeks + 1] = pos // 60
    busy, playing, rep, err, ended, pend_ctrl = fw.open, false, false, false, false, nil
  elseif a == 0x2006 then vols[#vols + 1] = v
  elseif a == 0x2007 then ctrl[#ctrl + 1] = v; if busy == 0 then pend_ctrl = { v, lag } end end
end, emu.callbackType.write, 0x802000, 0x802007)
local function firmware()
  local t = trk and fw.titles[trk + 1]
  if busy > 0 then
    busy = busy - 1
    if busy == 0 and (not t or t.bad) then err, ended = true, true end
  end
  if pend_ctrl then
    pend_ctrl[2] = pend_ctrl[2] - 1
    if pend_ctrl[2] <= 0 then rep = pend_ctrl[1] & 2 > 0; playing = pend_ctrl[1] & 1 > 0 and not ended; pend_ctrl = nil end
  end
  if playing then
    pos = pos + 1
    if pos >= t.len then if rep then pos, loops = 0, loops + 1 else playing, ended = false, true end end
  end
  if frame % 2 == 0 then
    seq = seq + 1
    rom16(0xDF01, pos // 60); rom(0xDF03, t and math.min(225, pos * 225 // t.len) or 0)
    for i = 0, 7 do rom(0xDF04 + i, playing and (frame // 4 * (i + 3) * 37) or 0) end
    rom(0xDF00, seq)
  end
  if frame % 60 == 0 then rom16(0xDF14, t and not t.bad and fw.rate or 0) end
end

-- ---------------------------------------------------------------- roteiro
local pad = {}
emu.addEventCallback(function() emu.setInput(pad, 0, 0) end, emu.eventType.inputPolled)
local function wait(n) for _ = 1, n do coroutine.yield() end end
local function press(...) for _, b in ipairs({ ... }) do pad[b] = true end; wait(3); pad = {}; wait(3) end
local function until_(c, n) for i = 1, n do if c() then return i end; coroutine.yield() end; return nil end
local STOP, PLAY, PAUSE = 0, 1, 2
local function list(n, len) for i = 1, n do fw.titles[i] = { name = string.format("faixa %02d", i), len = len, dur = len // 60 } end end
local function str(t) return table.concat(t, " ") end
local CASES = {}

function CASES.geral()
  list(12, 1800)
  fw.titles[6].name = "Cora\xE7\xE3o S\xE3o Jo\xE3o \xC9 \xDCber " .. string.rep("x", 60)
  fw.titles[7].dur = 0                              -- duracao desconhecida
  fw.titles[8].bad = true
  fw.first, fw.more, fw.open = 5, 201, 40
  tables(); coroutine.yield()
  check(until_(function() return trk end, 60) and trk == 5, "pede sozinha a faixa inicial (5)")
  check(#ctrl == 0, "nao manda tocar enquanto o firmware abre")
  check(until_(function() return playing end, 60), "comeca a tocar sozinha")
  check(vols[#vols] == 12 * 17, "volume inicial 12 = " .. tostring(vols[#vols]))
  check(r8("cursor") == 5, "cursor na faixa inicial")
  wait(130)
  check(r16("elapsed") >= 1 and r16("elapsed") == pos // 60, "relogio segue o firmware: " .. r16("elapsed"))
  check(row(7) == "  /00:30 44kHz", "linha 7: [" .. row(7) .. "]")
  check(row(8) == "  06/12 OFF", "linha 8: [" .. row(8) .. "]")
  check(row(9) == "  +201 MORE", "musicas que nao couberam: [" .. row(9) .. "]")
  check(row(24):find("06. .+  00:30$"), "faixa 6 na lista: [" .. row(24) .. "]")
  check(row(25) == "  07. faixa 07", "duracao desconhecida em branco: [" .. row(25) .. "]")
  local s = 0; for i = 0, 15 do s = s + r8("bar_h", i) end
  check(s > 40, "espectro sobe (" .. s .. ")")
  check(math.abs(emu.read(0, emu.memType.snesSpriteRam) - (8 + pos * 225 // 1800)) <= 1, "marcador da busca no lugar")
  shot("tocando")
  local seen = {}
  for _ = 1, 760 do seen[row(10)] = true; coroutine.yield() end
  local all = ""; for k in pairs(seen) do all = all .. "|" .. k end
  check(all:find("Cora\xE7\xE3o S\xE3o Jo\xE3o \xC9 \xDCber xx", 1, true), "titulo com acentos no letreiro")
  local w = 0; for k in pairs(seen) do local n = select(2, k:gsub("x", "")); w = math.max(w, n) end
  check(w == 28, "letreiro passa pelo meio do titulo de 63 letras")
  -- pausa
  press("b"); wait(5); local p = pos
  check(r8("state") == PAUSE and not playing, "B pausa"); wait(60); check(pos == p, "parado na pausa"); shot("pausado")
  press("b"); check(until_(function() return playing end, 20) and trk == 5 and #plays == 1, "B retoma a mesma faixa, sem pedir de novo")
  -- busca
  press("left"); check(until_(function() return playing end, 90) and seeks[#seeks] == p // 60 - 10, "esquerda: 10 s para tras (" .. seeks[#seeks] .. ")")
  local e = r16("elapsed"); press("right"); press("right")
  check(seeks[#seeks] >= e + 20 and seeks[#seeks] <= e + 21, "direita duas vezes: soma 20 s, mesmo com a faixa abrindo (" .. seeks[#seeks] .. ")")
  until_(function() return playing end, 90); press("right"); check(seeks[#seeks] == 29, "busca nao passa do fim (" .. seeks[#seeks] .. ")")
  until_(function() return playing end, 90)
  -- fim da faixa, duracao desconhecida
  check(until_(function() return playing and trk == 6 end, 200), "ao acabar, toca a proxima (7)"); wait(70)
  check(row(7) == "  /--:-- 44kHz", "linha 7 sem duracao: [" .. row(7) .. "]")
  press("right"); check(seeks[#seeks] >= 10, "busca com duracao desconhecida"); until_(function() return playing end, 90)
  -- faixa com erro
  press("r"); check(trk == 7, "R pede a proxima (8, com erro)")
  check(until_(function() return playing end, 200) and trk == 8, "faixa que nao abre e pulada")
  press("l"); check(trk == 7, "L pede a anterior"); until_(function() return playing end, 200)
  -- cursor, A, Start
  press("up"); press("up"); press("a"); check(trk == 3, "A toca a faixa do cursor (4)"); press("start"); wait(60)
  check(r8("state") == STOP and not playing and r16("elapsed") == 0, "Start para, mesmo com a faixa abrindo")
  press("b"); check(until_(function() return playing end, 90) and trk == 3, "B parado toca a do cursor")
  press("r"); press("b"); wait(80); check(r8("state") == PAUSE and not playing and trk == 4, "pausar com a faixa abrindo: nao toca")
  press("right"); wait(80); check(r8("state") == PAUSE and not playing and seeks[#seeks] == 10 and r16("elapsed") == 10, "busca pausado continua pausado, relogio em 10")
  press("b"); check(until_(function() return playing end, 20) and pos // 60 == 10, "retoma dali")
  for _ = 1, 5 do press("x") end; check(vols[#vols] == 255 and r8("vol") == 15, "X: volume maximo")
  for _ = 1, 18 do press("y") end; check(vols[#vols] == 0 and r8("vol") == 0, "Y: volume zero")
  -- fim da lista
  press("start"); for _ = 1, 12 do press("down") end; press("a"); until_(function() return playing end, 90)
  check(trk == 11, "ultima faixa"); pos = 1790
  check(until_(function() return r8("state") == STOP end, 60), "modo OFF: para no fim da lista")
  local n = #plays; wait(200); check(#plays == n, "e fica parada"); shot("parado")
  local b = 0; for i = 0, 15 do b = b + r8("bar_h", i) end
  check(b == 0 and emu.read(0, emu.memType.snesSpriteRam) == 8, "parado: barras no chao e marcador no inicio")
end

function CASES.modos()
  list(8, 40); fw.open = 2; fw.titles[3].bad = true; tables(); coroutine.yield()
  until_(function() return playing end, 60)
  press("select"); check(rep and r8("mode") == 1, "ONE liga a repeticao no firmware sem parar")
  local n = #plays; wait(180); check(#plays == n and loops >= 3, "ONE: o firmware repete (" .. loops .. " voltas)")
  press("b"); wait(10); press("b"); wait(10); check(rep and playing, "continua repetindo depois da pausa")
  press("select"); check(not rep and playing and r8("mode") == 2, "ALL desliga a repeticao da faixa")
  plays = {}; wait(700); local s = str(plays)
  check(s:find("6 7 0 1 2 3 4", 1, true), "ALL: da a volta na lista: " .. s)
  local function order() local t = {}; for i = 0, 7 do t[#t + 1] = r8("order", i) end; return t end
  local function perm(t) local c = {}; for _, v in ipairs(t) do c[v] = (c[v] or 0) + 1 end; for i = 0, 7 do if c[i] ~= 1 then return false end end; return true end
  until_(function() return playing end, 60); press("select"); local o1 = order()
  check(r8("mode") == 3 and perm(o1) and o1[1] == trk, "SHUF: cada faixa uma vez, a atual primeiro: " .. str(o1))
  plays = { trk }; check(until_(function() return r8("state") == STOP end, 1500), "SHUF para no fim")
  check(str(plays) == str(o1), "e tocou na ordem: " .. str(plays))
  press("select"); press("a"); until_(function() return playing end, 60)
  check(r8("mode") == 4, "SH+AL"); plays = {}; wait(800); check(#plays >= 12, "SH+AL recomeca a lista: " .. str(plays))
  press("select"); wait(5); check(str(order()) == "0 1 2 3 4 5 6 7", "OFF: volta a ordem normal")
  local o2; press("select"); press("select"); press("select"); o2 = order()
  check(str(o2) ~= str(o1), "outro embaralhamento em outro momento: " .. str(o2))
end

function CASES.erros()
  list(5, 100); for _, t in ipairs(fw.titles) do t.bad = true end; fw.first = 200; tables(); coroutine.yield()
  check(until_(function() return #plays > 0 end, 60) and trk == 0, "faixa inicial invalida: comeca na primeira")
  wait(200); check(r8("state") == STOP and #plays == 5, "nenhuma toca: tenta cada uma e para (" .. str(plays) .. ")")
  press("select"); press("select"); press("a"); wait(300)
  check(r8("state") == STOP and #plays == 10, "em ALL tambem para (" .. #plays .. ")")
  fw.titles[2].bad = false; press("a"); check(until_(function() return playing end, 200) and trk == 1, "e volta a tocar quando uma presta")
  -- firmware que aceita a faixa mas nunca a toca
  lag = 1e9; press("l"); check(until_(function() return trk ~= 0 end, 400), "faixa que nunca comeca: passa adiante"); lag = 1
end

function CASES.vazia()
  tables(); coroutine.yield(); wait(60); shot("vazia")
  check(row(10):find("NO MUSIC IN THIS FOLDER", 1, true), "aviso: [" .. row(10) .. "]")
  for _, b in ipairs({ "a", "b", "l", "r", "left", "right", "select", "start", "down" }) do press(b) end
  check(#plays == 0 and #ctrl == 0, "nenhum pedido ao firmware")
end

function CASES.semcore()
  list(3, 100); fw.id = "\0\0\0\0\0\0"; tables(); coroutine.yield(); wait(60); shot("semcore")
  check(row(10):find("SNESAMP CORE NOT LOADED", 1, true), "aviso: [" .. row(10) .. "]"); press("a"); check(#plays == 0, "nenhum pedido")
end

function CASES.cheia()
  list(99, 8); fw.titles[99].len = 60; fw.first = 98; fw.more = 5; fw.open = 1; tables(); coroutine.yield()
  check(until_(function() return playing end, 60) and trk == 98, "comeca na 99a de 99"); wait(10)
  check(row(26):find("99. faixa 99", 1, true) and row(19):find("92. ", 1, true), "lista rolada ate o fim: [" .. row(26) .. "]")
  check(row(9) == "  +5 MORE", "[" .. row(9) .. "]"); shot("cheia")
  press("select"); press("select"); plays = {}; wait(99 * 14)
  local ok = #plays >= 99; for i = 1, math.min(#plays, 99) do ok = ok and plays[i] == i - 1 end
  check(ok, "99 faixas em ordem, sem pular nenhuma (" .. #plays .. ")")
end

local co = coroutine.create(CASES[CASE])
assert(coroutine.resume(co))
local done = false
emu.addEventCallback(function()
  if done then return end
  frame = frame + 1; firmware()
  local ok, e = coroutine.resume(co)
  if not ok then check(false, "erro no roteiro: " .. tostring(e)) end
  if not ok or coroutine.status(co) == "dead" then
    done = true
    check(emu.read(0x6C, emu.memType.spcDspRegisters) == 0x20, "DSP fora do mudo")
    local txt, n_err, n = PPU.relatorio(); check(n_err == 0, "escritas no PPU fora da janela: " .. n_err .. " de " .. n); if n_err > 0 then log(txt) end
    log(fails == 0 and "PASSOU" or "FALHOU"); f:close(); emu.stop(fails == 0 and 0 or 1)
  end
end, emu.eventType.endFrame)
