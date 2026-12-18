-- Etapa 1.9: roda FRAMES quadros (padrao 3600 = 60 s NTSC) e confere o streaming.
-- Env: OUT (pasta), LABELS (build/labels.txt), FRAMES, MIN_FILL (padrao 8)
local OUT = os.getenv("OUT") or "."
local FRAMES = tonumber(os.getenv("FRAMES") or "3600")
local L = {}
for line in io.lines(os.getenv("LABELS") or "build/labels.txt") do
  local a, n = line:match("al (%x+) %.([%w_]+)")
  if a then L[n] = tonumber(a, 16) end
end
local MEM = emu.memType.snesMemory
local function r8(n, i) return emu.read(0x7E0000 + L[n] + (i or 0), MEM) end
local function r16(n) return r8(n) + 256 * r8(n, 1) end
local log = io.open(OUT .. "/stream_test.txt", "w")
local frame, env_ok, last_total, stalls, kon_seen = 0, 0, 0, 0, false
local function finish(ok, msg)
  log:write((ok and "PASSOU: " or "FALHOU: ") .. msg .. "\n"); log:close()
  emu.stop(ok and 0 or 1)
end
emu.addEventCallback(function()
  frame = frame + 1
  local u = r16("underruns")
  if u ~= (last_u or 0) then
    last_u = u
    local z = {}
    for i = 0, 0x12 do z[#z + 1] = string.format("%02X", emu.read(i, emu.memType.spcRam)) end
    log:write(string.format("underrun #%d no quadro %d; wtotal=%d rpos=%d flags=%d; SPC zp: %s\n", u, frame, r16("wtotal"), r16("rpos"), r8("flags"), table.concat(z, " ")))
  end
  local v = emu.getState()
  local env = v["spc.dsp.voices[0].envVolume"] or 0
  if env > 0 then env_ok = env_ok + 1 end
  if frame % (tonumber(os.getenv('LOGEVERY') or '300')) == 0 then
    log:write(string.format("q%d fill=%d warm=%d wt=%d rp=%d fl=%d mark=%02X underruns=%d errs=%d loops=%d fill_min=%d sent=%d env=%d\n",
      frame, r16("fill"), r8("warm"), r16("wtotal"), r16("rpos"), r8("flags"), r8("mark"), r16("underruns"), r8("errs"), r16("loops"), r16("fill_min"), r16("total_sent"), env))
    if os.getenv('ZP') then
      local z = {}
      for i = 0, 0x17 do z[#z + 1] = string.format("%02X", emu.read(i, emu.memType.spcRam)) end
      log:write("   zp: " .. table.concat(z, " ") .. "\n")
    end
    log:flush()
  end
  if frame >= FRAMES then
    local ur, er = r16("underruns"), r8("errs")
    local fm = r16("fill_min")
    local msg = string.format("quadros=%d underruns=%d errs=%d fill_min=%d loops=%d quadros_com_envelope=%d",
      frame, ur, er, fm, r16("loops"), env_ok)
    if r8("mark") ~= 0x5A then return finish(false, "nao chegou ao laco principal; " .. msg) end
    if ur > 0 then return finish(false, msg) end
    if er > 0 then return finish(false, msg) end
    if fm < tonumber(os.getenv("MIN_FILL") or "8") then return finish(false, msg) end
    if env_ok < frame * 0.9 then return finish(false, "voz 0 quase sempre muda; " .. msg) end
    finish(true, msg)
  end
end, emu.eventType.endFrame)
