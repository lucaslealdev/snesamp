-- Etapa 1.5/1.9: compara a posicao real do DSP (voz 0, brrAddress) com a estimativa do driver (rtotal por timer).
-- A diferenca deve ser constante (avanco do decodificador); deriva = max - min. Env: FRAMES (padrao 3600)
local OUT = os.getenv("OUT") or "."
local FRAMES = tonumber(os.getenv("FRAMES") or "3600")
local RING, NB = 0x600, 1600
local f = io.open(OUT .. "/estimator_test.txt", "w")
local frame, dmin, dmax, n = 0, 1e9, -1e9, 0
local ref, prev, wraps
wraps = 0
emu.addEventCallback(function()
  frame = frame + 1
  local st = emu.getState()
  local addr = st["spc.dsp.voices[0].brrAddress"]
  if frame == 1 then
    for k, v in pairs(st) do if tostring(k):match("^spc%.dsp%.voices%[0%]") then f:write(k .. "=" .. tostring(v) .. "\n") end end
  end
  local rt = emu.read(0x0A, emu.memType.spcRam) + 256 * emu.read(0x0B, emu.memType.spcRam)
  if prev and rt < prev - 30000 then wraps = wraps + 1 end
  prev = rt
  rt = rt + 65536 * wraps
  local playing = emu.read(0x02, emu.memType.spcRam)
  if frame > 60 and playing == 1 and addr and addr >= RING and addr < RING + NB * 9 then
    local blk = (addr - RING) // 9
    -- posicao absoluta estimada mod NB; diferenca com sinal em (-NB/2, NB/2]
    local d = (blk - rt) % NB
    if d > NB // 2 then d = d - NB end
    if not ref then ref = d end
    -- rtotal e 16 bits e nao e multiplo de 1600: desembrulha com a diferenca em relacao a ref
    d = d
    dmin = math.min(dmin, d); dmax = math.max(dmax, d); n = n + 1
  end
  if frame >= FRAMES then
    local ok = n > 0 and (dmax - dmin) <= 9
    f:write(string.format("%s: amostras=%d diferenca(bloco_dsp - rtotal) min=%d max=%d deriva=%d blocos\n", ok and "PASSOU" or "FALHOU", n, dmin, dmax, dmax - dmin))
    f:close(); emu.stop(ok and 0 or 1)
  end
end, emu.eventType.endFrame)
