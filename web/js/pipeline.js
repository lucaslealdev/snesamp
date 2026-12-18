// Uma faixa: PCM mono -> reamostra -> pre-enfase -> normaliza -> limita -> BRR (+ checagem da gaussiana) -> espectro.
// Roda no Web Worker (brr.worker.js) e no Node (tools/make_rom.mjs, testes).
import { resample, limitPeak, peakOf, gaussOverflows, lufs } from "./dsp.js";
import { applyFir, PREEMPH } from "./preemph.js";
import { encodeBrr, decodeBrr } from "./brr.js";
import { spectrum as makeSpectrum } from "./spectrum.js";
import { rateOf, keyEveryFor } from "./fit.js";

export const NORMALIZE_PEAK = 30000;      // modo "peak": pico alvo antes do limitador
// Modo "lufs" (padrao, etapa 8.3): todas as faixas no mesmo loudness medido, com o limitador segurando os picos.
// Alvo -14 LUFS (o de servicos de streaming). Taxas baixas soam mais baixas do que o LUFS diz (regra 2 da skill snes-musica):
// +3 dB ate 8 kHz, +1,5 dB a 11 kHz [ESTIMADO, nao ouvido neste projeto]. Ganho limitado a +24 dB (nao transformar quase-silencio em ruido).
export const LUFS_TARGET = -14;
export const perceptualDb = (rate) => (rate <= 8000 ? 3 : rate <= 11000 ? 1.5 : 0);
/** Pre-enfase "auto" (etapa 8, escolha A/B do usuario): forte ate 16 kHz, suave acima. */
export const autoPreemph = (pitch) => (pitch <= 0x800 ? "strong" : "soft");

/**
 * opts: {pitch, preemph: "auto"|"off"|"soft"|"strong", normalize: "lufs"|"peak"|"off" (true = lufs, false = off), spectrum: bool}
 * mono: Float64Array na escala int16, srcRate: taxa de origem. Retorna
 * {brr, spectrum, pitch, rate, durationS, peakIn, limit, gaussOverflows}.
 */
export function processTrack(mono, srcRate, opts, onProgress = () => {}) {
  const pitch = opts.pitch, rate = rateOf(pitch), keyEvery = keyEveryFor(pitch);
  if (!Number.isInteger(rate)) throw new Error("pitch sem taxa inteira: " + pitch);
  onProgress(0.02);
  let x = resample(mono, srcRate, rate);
  onProgress(0.2);
  const pre = !opts.preemph || opts.preemph === "auto" ? autoPreemph(pitch) : opts.preemph;
  x = applyFir(x, PREEMPH[pre]);
  const peakIn = peakOf(x);
  const mode = opts.normalize === false || opts.normalize === "off" ? "off" : opts.normalize === "peak" ? "peak" : "lufs";
  let gainDb = 0, loud = -Infinity;
  if (mode === "peak" && peakIn > 0) gainDb = 20 * Math.log10(NORMALIZE_PEAK / peakIn);
  if (mode === "lufs") {
    loud = lufs(x, rate);
    if (Number.isFinite(loud)) gainDb = Math.min(24, LUFS_TARGET + perceptualDb(rate) - loud);
    else if (peakIn > 0) gainDb = 20 * Math.log10(NORMALIZE_PEAK / peakIn);      // curto demais para medir: usa o pico
  }
  if (gainDb) { const g = 10 ** (gainDb / 20); for (let i = 0; i < x.length; i++) x[i] *= g; }
  // fim da faixa: rampa de 50 ms ate zero (8.4): a troca para a faixa seguinte no mesmo anel nao estala
  { const n = Math.min(x.length, Math.round(rate * 0.05)); for (let i = 0; i < n; i++) x[x.length - n + i] *= (n - 1 - i) / n; }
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
  return { brr, spectrum: spec, pitch, keyEvery, rate, durationS: Math.round(mono.length / srcRate), peakIn, limit: L, gaussOverflows: over, preemph: pre, normalize: mode, lufsIn: loud, gainDb };
}
