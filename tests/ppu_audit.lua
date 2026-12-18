-- ppu_audit_nucleo.lua — acusa escritas em VRAM, OAM e CGRAM que o PPU de verdade descarta ou manda para o lugar errado.
-- Módulo: A = dofile(...); A.inicia{ simbolos = arq, estrito = bool }; A.relatorio() -> texto, erros, escritas.
-- Usado por ppu_audit.lua (linha de comando) e pelo modelo da snes-criacao (teste/ppu_audit.lua é cópia deste arquivo).
--
-- Janela permitida (manual oficial, Book I): VRAM e OAM em V-blank ou forced blank; CGRAM também em H-blank.
-- Brilho 0 NÃO é forced blank. Escrita da CPU é conferida uma a uma; DMA geral, no 1º e no último byte de cada canal
-- (a que começa no V-blank e invade a imagem aparece como "fim"); HDMA à parte (para CGRAM em H-blank é permitida).
-- "aviso": CGRAM escrita em forced blank no meio da imagem. O manual permite; há relato de campo de cores erradas num
-- SNES Jr. (1-CHIP). Só vira erro com estrito = true.
local A = {}
local DBG = emu.memType.snesDebug or emu.memType.snesMemory
local ALVO = { [0x04] = "OAM", [0x18] = "VRAM", [0x19] = "VRAM", [0x22] = "CGRAM" }
-- registradores (deslocamento a partir de $43x1) escritos por cada modo de transferência
local MODOS = { [0] = {0}, {0,1}, {0,0}, {0,0,1,1}, {0,1,2,3}, {0,1,0,1}, {0,0}, {0,0,1,1} }
local H_INI, H_FIM = 1096, 4            -- H-blank em ciclos mestres dentro da linha (pontos 274 a 1)
local estrito, quadro = false, 0
local erros, escritas, ultima = 0, 0, 0
local sitios, ordem = {}, {}
local fila, hdma = {}, 0
local rotulos = {}

local function le_simbolos(arq)
  for l in io.lines(arq) do
    local a, n = l:match("^al (%x+) %.(%S+)")                 -- ld65 -Ln
    if not a then                                             -- asar/WLA: "bb:aaaa nome"
      local b, o, m = l:match("^(%x%x):(%x%x%x%x) ([%a_.]%S*)$")
      if b then a, n = b .. o, m end
    end
    if a then
      local e = tonumber(a, 16)
      if (e & 0xFFFF) >= 0x8000 or (e & 0x400000) ~= 0 then rotulos[#rotulos + 1] = { e & 0x7FFFFF, n } end
    end
  end
  table.sort(rotulos, function(x, y) return x[1] < y[1] end)
end
local function nome_de(pc)
  pc = pc & 0x7FFFFF                                          -- $80+ e $00+ são espelhos
  local lo, hi, m = 1, #rotulos, nil
  while lo <= hi do
    local k = (lo + hi) // 2
    if rotulos[k][1] <= pc then m = k; lo = k + 1 else hi = k - 1 end
  end
  if not m or rotulos[m][1] >> 16 ~= pc >> 16 then return "" end
  return string.format(" %s+%d", rotulos[m][2], pc - rotulos[m][1])
end

local function registra(classe, quem, alvo, pc, s)
  if classe == "ERRO" then erros = erros + 1 end
  local k = classe .. quem .. alvo .. (pc or "")             -- pc nil: HDMA (o PC do momento não diz nada)
  local e = sitios[k]
  if not e then
    e = { n = 0, q1 = quadro, txt = string.format("%-5s %-10s %-5s %slinha %d h %d%s", classe, quem, alvo,
      pc and string.format("pc %02X:%04X%s ", pc >> 16, pc & 0xFFFF, nome_de(pc)) or "", s["ppu.scanline"], s["memoryManager.hClock"],
      s["ppu.forcedBlank"] and " (forced blank)" or "") }
    sitios[k] = e; ordem[#ordem + 1] = e
  end
  e.n = e.n + 1; e.q2 = quadro
end

local function confere(quem, alvo, pc, s)
  escritas = escritas + 1
  local linha, altura = s["ppu.scanline"], s["ppu.overscanMode"] and 239 or 224
  if linha > altura then
    if not s["ppu.forcedBlank"] and linha > ultima then ultima = linha end
    return
  end
  local h = s["memoryManager.hClock"]
  if alvo == "CGRAM" and (h >= H_INI or h < H_FIM) then return end
  if s["ppu.forcedBlank"] then
    if alvo == "CGRAM" then registra(estrito and "ERRO" or "aviso", quem, alvo, pc, s) end
    return
  end
  registra("ERRO", quem, alvo, pc, s)
end

local function pc_de(s) return s["cpu.k"] << 16 | s["cpu.pc"] end   -- PC da instrução SEGUINTE à escrita
local function regs_do_canal(c)
  local t, base = {}, emu.read(0x4301 + c * 16, DBG)
  for _, d in ipairs(MODOS[emu.read(0x4300 + c * 16, DBG) & 7]) do t[(base + d) & 0xFF] = true end
  return t
end

local function ao_disparar(_, v)                              -- $420B: canais que escrevem em OAM/VRAM/CGRAM
  fila = {}
  if v == 0 then return end
  local pc
  for c = 0, 7 do
    if v & (1 << c) ~= 0 and emu.read(0x4300 + c * 16, DBG) & 0x80 == 0 then
      local regs, n = regs_do_canal(c), emu.read(0x4305 + c * 16, DBG) | emu.read(0x4306 + c * 16, DBG) << 8
      if regs[0x04] or regs[0x18] or regs[0x19] or regs[0x22] then
        pc = pc or pc_de(emu.getState())
        local vig = 0                                         -- quantos dos n bytes caem em registrador vigiado
        local modo, base = MODOS[emu.read(0x4300 + c * 16, DBG) & 7], emu.read(0x4301 + c * 16, DBG)
        if n == 0 then n = 65536 end
        for i, d in ipairs(modo) do
          if ALVO[(base + d) & 0xFF] then vig = vig + (n + #modo - i) // #modo end
        end
        fila[#fila + 1] = { resta = vig, total = vig, regs = regs, pc = pc, c = c }
      end
    end
  end
end

local function ao_escrever(a)
  local reg = a & 0xFF
  local alvo = ALVO[reg]
  local d = fila[1]
  if d and a >> 16 == 0 and d.regs[reg] then
    local ini, fim = d.resta == d.total, d.resta == 1
    d.resta = d.resta - 1
    if fim then table.remove(fila, 1) end
    if ini or fim then confere("DMA" .. d.c .. (ini and " inicio" or " fim"), alvo, d.pc, emu.getState()) end
    return
  end
  local s = emu.getState()
  local h = s["memoryManager.hClock"]
  if hdma ~= 0 and a >> 16 == 0 and (h >= H_INI or h < 200) then
    for c = 0, 7 do
      if hdma & (1 << c) ~= 0 and regs_do_canal(c)[reg] then
        escritas = escritas + 1
        if alvo ~= "CGRAM" and not s["ppu.forcedBlank"] and s["ppu.scanline"] <= (s["ppu.overscanMode"] and 239 or 224) then
          registra("ERRO", "HDMA" .. c, alvo, nil, s)
        end
        return
      end
    end
  end
  confere("CPU", alvo, pc_de(s), s)
end

function A.inicia(o)
  o = o or {}
  estrito = o.estrito or false
  if o.simbolos then le_simbolos(o.simbolos) end
  for b = 0, 0xBF do
    if b & 0x40 == 0 then                                     -- callback é por banco exato: todos os espelhos
      local e, W = b << 16, emu.callbackType.write
      emu.addMemoryCallback(ao_escrever, W, e + 0x2104, e + 0x2104)
      emu.addMemoryCallback(ao_escrever, W, e + 0x2118, e + 0x2119)
      emu.addMemoryCallback(ao_escrever, W, e + 0x2122, e + 0x2122)
      emu.addMemoryCallback(ao_disparar, W, e + 0x420B, e + 0x420B)
      emu.addMemoryCallback(function(_, v) hdma = v end, W, e + 0x420C, e + 0x420C)
    end
  end
  emu.addEventCallback(function() quadro = quadro + 1 end, emu.eventType.endFrame)
end

-- "escritas" = pontos conferidos: 0 quer dizer que nada foi conferido, não que está tudo certo.
-- "ultima_linha" = linha de V-blank mais tardia com a tela ligada (a folga até a linha 261).
function A.relatorio()
  local t = { string.format("quadros=%d erros=%d sitios=%d escritas=%d ultima_linha=%d", quadro, erros, #ordem, escritas, ultima) }
  for _, e in ipairs(ordem) do t[#t + 1] = string.format("%6dx q%d-%d %s", e.n, e.q1, e.q2, e.txt) end
  return table.concat(t, "\n") .. "\n", erros, escritas
end
return A
