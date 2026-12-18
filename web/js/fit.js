// Orcamento de ROM e auto-ajuste de taxa. Taxas por valor de pitch do DSP: taxa = pitch * 32000 / 4096.
export const PITCHES = [0x300, 0x400, 0x580, 0x800, 0xB00, 0x1000];
export const rateOf = (p) => (p * 32000) / 4096;
export const SPECTRUM_FPS = 30;
export const WARN_BELOW_PITCH = 0x400;              // abaixo de 8 kHz: aviso
// D10 (PLANO.md): padrao provisorio de 16 kHz. O modo automatico nunca passa disso; taxas maiores so por escolha manual
// da faixa. Rever apos a interface (etapa 6.7), quando o custo de CPU com a UI estiver medido.
export const AUTO_MAX_PITCH = 0x800;

/** Bytes de BRR de uma faixa de `sec` segundos no pitch p (mesma conta do codificador: ceil(amostras/16) blocos de 9 B). */
export const brrBytes = (sec, p) => Math.ceil(Math.round(sec * rateOf(p)) / 16) * 9;
export const spectrumBytes = (sec) => Math.ceil(sec * SPECTRUM_FPS) * 8;

/** Pior caso de perda por alinhamento: ate 8 B por faixa (multiplo de 9) mais ate 8 B no fim de cada banco de 64 KB; espectro: ate 7 B. */
function wasteBound(bytes) { return 16 + Math.ceil(bytes / 65536) * 8; }

/** Bytes que uma faixa ocupa na ROM (limite superior). */
export function trackCost(sec, p, withSpectrum) {
  const b = brrBytes(sec, p) + (withSpectrum ? spectrumBytes(sec) : 0);
  return b + wasteBound(b);
}

/** Orcamento: area de dados do template (dataStart ate usableEnd). */
export const budgetOf = (m, usableEnd) => usableEnd - m.dataStart;

/**
 * tracks: [{sec, pitch?}] (pitch fixo = "travado" pelo usuario). Escolhe a MAIOR taxa comum (ate AUTO_MAX_PITCH) para as faixas
 * nao travadas tal que tudo caiba. Retorna {pitches: [...], total, budget, warn: [indices abaixo de 8 kHz]} ou null se nem a menor cabe.
 */
export function fit(tracks, budget, withSpectrum = true) {
  const costOf = (p) => tracks.reduce((a, t) => a + trackCost(t.sec, t.pitch || p, withSpectrum), 0);
  for (const p of PITCHES.filter((q) => q <= AUTO_MAX_PITCH).reverse()) {
    const total = costOf(p);
    if (total <= budget) {
      const pitches = tracks.map((t) => t.pitch || p);
      return { pitches, total, budget, warn: pitches.flatMap((q, i) => (q < WARN_BELOW_PITCH ? [i] : [])) };
    }
  }
  return null;
}

export const minutes = (tracks) => tracks.reduce((a, t) => a + t.sec, 0) / 60;
export const fmtRate = (p) => `${(rateOf(p) / 1000).toFixed(rateOf(p) % 1000 ? 1 : 0)} kHz`;

/** Blocos por segundo = pitch*125/256 (taxa/16). */
export const blocksPerSec = (p) => (p * 125) / 256;
/** Intervalo de keyframes em blocos: a maior potencia de 2 <= 0,5 s (o player faz seek com uma mascara AND). */
export function keyEveryFor(p) { return 2 ** Math.floor(Math.log2(blocksPerSec(p) / 2)); }
