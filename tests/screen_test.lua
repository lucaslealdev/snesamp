-- Etapas 2-3: confere o texto desenhado pelo 65816 (tilemap do BG3 no VRAM) com o esperado pelo gerador Python,
-- o laco principal e o joypad. Env: EXPECTED (build/expected_screen.txt, linhas "linha:texto"), OUT, LABELS.
-- Saida: $OUT/screen_test.txt e screen_test.png
local OUT = os.getenv("OUT") or "."
local L = {}
for line in io.lines(os.getenv("LABELS") or "build/labels.txt") do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local function r8(n, i) return emu.read(0x7E0000 + L[n] + (i or 0), emu.memType.snesMemory) end
local f = io.open(OUT .. "/screen_test.txt", "w")
local frame, ok = 0, true
local function falha(m) ok = false; f:write("ERRADO: " .. m .. "\n") end
emu.addEventCallback(function()
  if frame >= 40 then emu.setInput({ a = true, start = true }, 0, 0) end
end, emu.eventType.inputPolled)
emu.addEventCallback(function()
  frame = frame + 1
  if frame ~= 100 then return end
  -- tilemap do BG3: palavra $0800 = byte $1000 do VRAM; tile = ASCII - 32, atributo $04 (paleta 1)
  local rows = {}
  for r = 0, 27 do
    local t = {}
    for c = 0, 31 do
      local a = 0x1000 + (r * 32 + c) * 2
      local tile, attr = emu.read(a, emu.memType.snesVideoRam), emu.read(a + 1, emu.memType.snesVideoRam)
      if tile ~= 0 and (attr & 0x20) == 0 then falha(string.format("texto sem prioridade (atributo %02X) na celula (%d,%d)", attr, r, c)) end
      t[#t + 1] = string.char(tile < 96 and tile + 32 or tile + 64)
    end
    rows[r] = table.concat(t)
  end
  local want = {}
  for line in io.lines(os.getenv("EXPECTED")) do
    local r, txt = line:match("^(%d+):(.*)$")
    want[tonumber(r)] = txt
  end
  for r = 0, 27 do
    if want[r] == "*" then goto continue end
    local e = (want[r] or ""):gsub("%s+$", "")
    local g = rows[r]:gsub("%s+$", "")
    if e ~= g then falha(string.format("linha %d: esperado %q obtido %q", r, e, g)) end
    if e ~= "" then f:write(string.format("linha %2d ok: %s\n", r, g)) end
    ::continue::
  end
  -- ha pixels brancos (texto) e o fundo azul na tela
  local buf = emu.getScreenBuffer()
  local brancos, fundo = 0, 0
  for _, c in ipairs(buf) do
    local rgb = c & 0xFFFFFF
    if (rgb >> 16) > 0xD0 and ((rgb >> 8) & 255) > 0xD0 and (rgb & 255) > 0xD0 then brancos = brancos + 1 end
  end
  f:write(string.format("pixels brancos=%d fundo azul=%d\n", brancos, fundo))
  if brancos < 200 then falha("tela sem texto branco") end
  local png = io.open(OUT .. "/screen_test.png", "wb"); png:write(emu.takeScreenshot()); png:close()
  local joy = r8("joy") + 256 * r8("joy", 1)
  f:write(string.format("mark=%02X joy=$%04X\n", r8("mark"), joy))
  if joy ~= 0x1080 then falha("joypad: esperado $1080 (A+Start)") end
  if r8("mark") ~= 0x5A then falha("laco principal nao alcancado") end
  f:write(ok and "PASSOU\n" or "FALHOU\n"); f:close()
  emu.stop(ok and 0 or 1)
end, emu.eventType.endFrame)
