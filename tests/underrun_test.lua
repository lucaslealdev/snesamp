-- Recuperacao de subfluxo: o driver e enganado (rtotal += 1700) e o player deve recomecar do keyframe, sem perder a posicao.
local OUT = os.getenv("OUT") or "."
local L = {}
for line in io.lines(os.getenv("LABELS") or "build/labels.txt") do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local function r8(n, i) local a = L[n]; if a < 0x2000 then a = 0x7E0000 + a end; return emu.read(a + (i or 0), emu.memType.snesMemory) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local function env() return emu.getState()["spc.dsp.voices[0].envVolume"] or 0 end
local f = io.open(OUT .. "/underrun_test.txt", "w")
local frame, fails, before = 0, 0, 0
local function check(c, m) if not c then fails = fails + 1 end; f:write((c and "ok    " or "ERRADO") .. string.format(" [q%d] ", frame) .. m .. "\n"); f:flush() end
local pressing = {}
emu.addEventCallback(function() local t = {}; for b, n in pairs(pressing) do if n > 0 then t[b] = true end end; emu.setInput(t, 0, 0) end, emu.eventType.inputPolled)
emu.addEventCallback(function()
  frame = frame + 1
  for b, n in pairs(pressing) do if n > 0 then pressing[b] = n - 1 end end
  if frame == 60 then pressing.a = 3 end
  if frame == 400 then
    before = r16("elapsed")
    check(r8("state") == 1 and env() > 1500 and r16("underruns") == 0, "tocando antes da falha: t=" .. before .. " s")
    local lo, hi = emu.read(0x0A, emu.memType.spcRam), emu.read(0x0B, emu.memType.spcRam)
    local v = (lo + 256 * hi + 1700) & 0xFFFF
    emu.write(0x0A, v & 255, emu.memType.spcRam); emu.write(0x0B, v >> 8, emu.memType.spcRam)
  end
  if frame == 420 then check(r16("underruns") == 1, "o 65816 viu o subfluxo: underruns=" .. r16("underruns")) end
  if frame == 520 then
    local t = r16("elapsed")
    check(r8("state") == 1 and env() > 1500, "voltou a tocar: state=" .. r8("state") .. " env=" .. env())
    check(t >= before and t <= before + 3, "posicao preservada (" .. before .. " -> " .. t .. " s; 2 s depois ~" .. before + 2 .. ")")
    check(r8("errs") == 0, "sem erros de handshake")
  end
  if frame == 700 then check(r16("underruns") == 1 and r8("state") == 1, "estavel: um unico subfluxo, ainda tocando"); f:write(fails == 0 and "PASSOU\n" or "FALHOU\n"); f:close(); emu.stop(fails == 0 and 0 or 1) end
end, emu.eventType.endFrame)
