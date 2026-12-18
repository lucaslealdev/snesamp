-- Etapa 2: confere a tela de teste (cores nas posicoes esperadas), o laco principal e o joypad.
-- Saida: $OUT/screen_test.txt e $OUT/screen_test.png
local OUT = os.getenv("OUT") or "."
local L = {}
for line in io.lines(os.getenv("LABELS") or "build/labels.txt") do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local function r8(n, i) return emu.read(0x7E0000 + L[n] + (i or 0), emu.memType.snesMemory) end
local f = io.open(OUT .. "/screen_test.txt", "w")
local frame = 0
local function nearly(c, r, g, b)           -- c = 0xAARRGGBB
  local cr, cg, cb = (c >> 16) & 255, (c >> 8) & 255, c & 255
  return math.abs(cr - r) <= 8 and math.abs(cg - g) <= 8 and math.abs(cb - b) <= 8, cr, cg, cb
end
-- (x, y, nome, R, G, B): BGR555 $2000 = azul 8/31, $7FFF branco, $03E0 verde, $021F laranja (31,16,0)
local PONTOS = {
  { 3, 100, "moldura", 255, 255, 255 }, { 128, 48, "barra verde", 0, 255, 0 }, { 128, 96, "barra laranja", 255, 132, 0 },
  { 60, 140, "barra dividida esq (verde)", 0, 255, 0 }, { 200, 140, "barra dividida dir (laranja)", 255, 132, 0 },
  { 128, 200, "fundo", 0, 0, 66 },
}
emu.addEventCallback(function()
  if frame >= 40 then emu.setInput({ a = true, start = true }, 0, 0) end
end, emu.eventType.inputPolled)
emu.addEventCallback(function()
  frame = frame + 1
  if frame == 100 then
    local buf = emu.getScreenBuffer()
    local w = (#buf % 256 == 0 and #buf // 224 == 256 and 256) or (#buf // 239 == 256 and 256) or 512
    local h = #buf // w
    f:write(string.format("buffer %d px, %dx%d\n", #buf, w, h)); 
    local ok = true
    for _, p in ipairs(PONTOS) do
      local c = buf[p[2] * w + p[1] + 1]
      local bom, cr, cg, cb = nearly(c, p[4], p[5], p[6])
      f:write(string.format("%s (%d,%d): obtido %d,%d,%d esperado %d,%d,%d %s\n", p[3], p[1], p[2], cr, cg, cb, p[4], p[5], p[6], bom and "ok" or "ERRADO"))
      ok = ok and bom
    end
    local png = io.open(OUT .. "/screen_test.png", "wb"); png:write(emu.takeScreenshot()); png:close()
    local joy = r8("joy") + 256 * r8("joy", 1)
    f:write(string.format("mark=%02X frames=%d joy=$%04X\n", r8("mark"), r8("frames") + 256 * r8("frames", 1), joy))
    if joy ~= 0x1080 then ok = false; f:write("joypad: esperado $1080 (A+Start)\n") end
    if r8("mark") ~= 0x5A then ok = false; f:write("laco principal nao alcancado\n") end
    f:write(ok and "PASSOU\n" or "FALHOU\n"); f:close()
    emu.stop(ok and 0 or 1)
  end
end, emu.eventType.endFrame)
