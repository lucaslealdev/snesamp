-- Fumaca para qualquer ROM gerada com faixas: A toca a faixa 0; depois de ~6 s ela toca, sem subfluxo nem erros.
local OUT = os.getenv("OUT") or "."
local L = {}
for line in io.lines(os.getenv("LABELS") or "build/labels.txt") do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local f = io.open(OUT .. "/smoke_test.txt", "w")
local frame, pressing, envmax = 0, 0, 0
emu.addEventCallback(function() emu.setInput(pressing > 0 and { a = true } or {}, 0, 0) end, emu.eventType.inputPolled)
emu.addEventCallback(function()
  frame = frame + 1
  if pressing > 0 then pressing = pressing - 1 end
  if frame == 60 then pressing = 3 end
  envmax = math.max(envmax, emu.getState()["spc.dsp.voices[0].envVolume"] or 0)
  if frame == 420 then
    local ok = r8("state") == 1 and envmax > 1500 and r16("underruns") == 0 and r8("errs") == 0 and r16("elapsed") >= 4
    f:write(string.format("%s: state=%d faixas=%d tocando %d s, envelope max %d, underruns=%d errs=%d\n", ok and "PASSOU" or "FALHOU",
      r8("state"), r8("ntracks"), r16("elapsed"), envmax, r16("underruns"), r8("errs")))
    f:close(); emu.stop(ok and 0 or 1)
  end
end, emu.eventType.endFrame)
