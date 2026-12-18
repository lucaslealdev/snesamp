// Orcamento de ROM e auto-ajuste de taxa. Taxas por valor de pitch do DSP: taxa = pitch * 32000 / 4096.
export const PITCHES = [0x300, 0x400, 0x580, 0x800, 0xB00, 0x1000];
export const rateOf = (p) => (p * 32000) / 4096;
export const SPECTRUM_FPS = 30;
export const WARN_BELOW_PITCH = 0x400;              // abaixo de 8 kHz: aviso
// D10 (PLANO.md, revisada na etapa 6.7 com a CPU medida): o automatico tenta 32 kHz; se nao couber, 22 kHz; depois desce
// (16, 11, 8 kHz) ate caber; 6 kHz nao entra no automatico (AUTO_MIN_PITCH). Todas as faixas automaticas ficam na mesma taxa.
export const AUTO_MAX_PITCH = 0x1000;
// Piso do automatico (etapa 8, A/B rodada 2: 8 kHz empatou com 11 kHz; 6 kHz perdeu). 6 kHz so por escolha manual da faixa.
export const AUTO_MIN_PITCH = 0x400;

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

/**
 * Orcamento: bytes das regioes de dados do template (manifest.regions; sem elas, dataStart ate romSize). Com mais de uma regiao
 * (ExHiROM), o espectro de uma faixa nao pode cruzar o fim de uma regiao e e empurrado para a seguinte: desconta, por fronteira,
 * o maior espectro (que nao depende da taxa: 30 quadros/s).
 */
export function budgetOf(m, tracks = [], withSpectrum = true) {
  const regions = m.regions || [[m.dataStart, m.romSize]];
  const total = regions.reduce((a, [s, e]) => a + e - s, 0);
  const maxSpec = withSpectrum ? Math.max(0, ...tracks.map((t) => spectrumBytes(t.sec))) : 0;
  return total - (regions.length - 1) * maxSpec;
}

/**
 * tracks: [{sec, pitch?}] (pitch fixo = "travado" pelo usuario). 1) Escolhe a MAIOR taxa comum (entre AUTO_MIN_PITCH e
 * AUTO_MAX_PITCH) para as faixas nao travadas tal que tudo caiba. 2) Com o que sobrar, sobe um degrau em quantas faixas couber. Retorna {pitches: [...], total, budget, warn: [indices abaixo de 8 kHz]} ou null se nem a menor cabe.
 */
export function fit(tracks, budget, withSpectrum = true) {
  const costOf = (p) => tracks.reduce((a, t) => a + trackCost(t.sec, t.pitch || p, withSpectrum), 0);
  const auto = PITCHES.filter((q) => q <= AUTO_MAX_PITCH && q >= AUTO_MIN_PITCH);
  for (const p of [...auto].reverse()) {
    let total = costOf(p);
    if (total > budget) continue;
    const pitches = tracks.map((t) => t.pitch || p);
    // Sobrou espaco: sobe um degrau de taxa no maior numero possivel de faixas automaticas. As mais baratas de subir
    // (as mais curtas) vem primeiro; em empate, a ordem da playlist.
    const up = auto[auto.indexOf(p) + 1];
    if (up) {
      const cand = tracks.map((t, i) => ({ i, d: trackCost(t.sec, up, withSpectrum) - trackCost(t.sec, p, withSpectrum) }))
        .filter((c) => !tracks[c.i].pitch)
        .sort((x, y) => x.d - y.d || x.i - y.i);
      for (const c of cand) {
        if (total + c.d > budget) break;
        total += c.d;
        pitches[c.i] = up;
      }
    }
    return { pitches, total, budget, base: p, warn: pitches.flatMap((q, i) => (q < WARN_BELOW_PITCH ? [i] : [])) };
  }
  return null;
}

export const minutes = (tracks) => tracks.reduce((a, t) => a + t.sec, 0) / 60;
export const fmtRate = (p) => `${(rateOf(p) / 1000).toFixed(rateOf(p) % 1000 ? 1 : 0)} kHz`;

/** Blocos por segundo = pitch*125/256 (taxa/16). */
export const blocksPerSec = (p) => (p * 125) / 256;
/** Intervalo de keyframes em blocos: a maior potencia de 2 <= 0,5 s (o player faz seek com uma mascara AND). */
export function keyEveryFor(p) { return 2 ** Math.floor(Math.log2(blocksPerSec(p) / 2)); }
