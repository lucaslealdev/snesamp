-- Captura o player parado e tocando (usado por tools/make_showcase.sh). Saida: $OUT/parado.png e $OUT/tocando.png
local OUT = os.getenv("OUT") or "."
local frame, pressing = 0, 0
local function shot(n) local h = io.open(OUT .. "/" .. n .. ".png", "wb"); h:write(emu.takeScreenshot()); h:close() end
emu.addEventCallback(function() emu.setInput(pressing > 0 and { a = true } or {}, 0, 0) end, emu.eventType.inputPolled)
emu.addEventCallback(function()
  frame = frame + 1
  if pressing > 0 then pressing = pressing - 1 end
  if frame == 60 then shot("parado") end
  if frame == 90 then pressing = 3 end                    -- A = tocar
  if frame == 560 then shot("tocando"); emu.stop(0) end
end, emu.eventType.endFrame)
