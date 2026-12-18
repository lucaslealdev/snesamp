// Uma faixa: PCM mono -> reamostra -> pre-enfase -> normaliza -> limita -> BRR (+ checagem da gaussiana) -> espectro.
// Roda no Web Worker (brr.worker.js) e no Node (tools/make_rom.mjs, testes).
import { resample, limitPeak, peakOf, gaussOverflows } from "./dsp.js";
import { applyFir, PREEMPH } from "./preemph.js";
import { encodeBrr, decodeBrr } from "./brr.js";
import { spectrum as makeSpectrum } from "./spectrum.js";
import { rateOf, keyEveryFor } from "./fit.js";

export const NORMALIZE_PEAK = 30000;      // pico alvo antes do limitador (sobra margem para a pre-enfase e a gaussiana)

/**
 * opts: {pitch, preemph: "off"|"soft"|"strong", normalize: bool, spectrum: bool}
 * mono: Float64Array na escala int16, srcRate: taxa de origem. Retorna
 * {brr, spectrum, pitch, rate, durationS, peakIn, limit, gaussOverflows}.
 */
export function processTrack(mono, srcRate, opts, onProgress = () => {}) {
  const pitch = opts.pitch, rate = rateOf(pitch), keyEvery = keyEveryFor(pitch);
  if (!Number.isInteger(rate)) throw new Error("pitch sem taxa inteira: " + pitch);
  onProgress(0.02);
  let x = resample(mono, srcRate, rate);
  onProgress(0.2);
  x = applyFir(x, PREEMPH[opts.preemph || "off"]);
  const peakIn = peakOf(x);
  if (opts.normalize !== false && peakIn > 0) {
    const g = NORMALIZE_PEAK / peakIn;
    for (let i = 0; i < x.length; i++) x[i] *= g;
  }
  onProgress(0.3);
  // limitador de pico; se a gaussiana estourar, baixa o limite em passos de 100 (regra de snes-musica, brr.md)
  let L = 32000, y, brr, over = 0;
  for (;;) {
    y = limitPeak(x, L);
    brr = encodeBrr(y, (f) => onProgress(0.3 + 0.55 * f), keyEvery);
    over = gaussOverflows(decodeBrr(brr), pitch);
    if (over === 0 || L <= 20000) break;
    L -= 100;
  }
  onProgress(0.9);
  const spec = opts.spectrum === false ? new Uint8Array(0) : makeSpectrum(y, rate);
  onProgress(1);
  return { brr, spectrum: spec, pitch, keyEvery, rate, durationS: Math.round(mono.length / srcRate), peakIn, limit: L, gaussOverflows: over };
}
