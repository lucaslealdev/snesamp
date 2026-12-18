// Processamento de sinal antes do BRR: mono, reamostragem, limitador, ganho e verificacao da gaussiana.
// Tudo na escala int16 (+-32768) em Float64Array.
import { GAUSS } from "./gauss.js";

/** Canais (Float32Array[] em [-1,1]) -> mono na escala int16, media dos canais. */
export function mixToMono(channels) {
  const n = channels[0].length, out = new Float64Array(n), c = channels.length;
  for (let i = 0; i < n; i++) {
    let a = 0;
    for (let k = 0; k < c; k++) a += channels[k][i];
    out[i] = (a / c) * 32768;
  }
  return out;
}

function i0(x) {                 // Bessel I0 por serie
  let s = 1, t = 1;
  const q = (x * x) / 4;
  for (let k = 1; k < 60; k++) { t *= q / (k * k); s += t; if (t < 1e-14 * s) break; }
  return s;
}
function gcd(a, b) { while (b) [a, b] = [b, a % b]; return a; }

/**
 * Reamostragem com sinc janelada (Kaiser, beta 8,6), corte no Nyquist da menor taxa (anti-alias na reducao).
 * Banco polifasico quando a razao reduzida e pequena; senao calcula cada tap.
 */
export function resample(x, fsIn, fsOut, tapsPerPhase = 32, beta = 8.6) {
  if (fsIn === fsOut) return Float64Array.from(x);
  const g = gcd(fsIn, fsOut), up = fsOut / g, down = fsIn / g;
  const nOut = Math.ceil((x.length * up) / down);
  const cutoff = Math.min(1, up / down), half = tapsPerPhase >> 1;
  const winLen = (2 * half) / cutoff, span = Math.ceil(half / cutoff);
  const ntap = 2 * span, i0b = i0(beta);
  const tap = (d) => {
    const arg = Math.max(0, 1 - ((2 * d) / winLen) ** 2);
    const w = i0(beta * Math.sqrt(arg)) / i0b;
    const a = Math.PI * cutoff * d;
    return cutoff * (d === 0 ? 1 : Math.sin(a) / a) * w;
  };
  const out = new Float64Array(nOut);
  const bank = up * ntap <= 4e6 ? new Float64Array(up * ntap) : null;
  if (bank) {
    for (let p = 0; p < up; p++) {
      const frac = p / up;                                              // fase fracionaria do banco
      for (let j = 0; j < ntap; j++) bank[p * ntap + j] = tap(j - span + 1 - frac);
    }
  }
  for (let n = 0; n < nOut; n++) {
    const nd = n * down, base = Math.floor(nd / up), ph = nd % up, frac = ph / up;
    let acc = 0;
    for (let j = 0; j < ntap; j++) {
      const idx = base + j - span + 1;
      if (idx < 0 || idx >= x.length) continue;
      acc += x[idx] * (bank ? bank[ph * ntap + j] : tap(j - span + 1 - frac));
    }
    out[n] = acc;
  }
  return out;
}

export function peakOf(x) { let p = 0; for (let i = 0; i < x.length; i++) { const a = Math.abs(x[i]); if (a > p) p = a; } return p; }

/** Limitador de pico com antevisao (port de brr.limit_peak): ganho <= L/|x| em toda amostra, sem clipe duro. */
export function limitPeak(x, L = 32000, attack = 32, release = 1600) {
  const n = x.length, need = new Float64Array(n);
  let mn = 1;
  for (let i = 0; i < n; i++) { need[i] = Math.min(1, L / Math.max(Math.abs(x[i]), 1e-9)); if (need[i] < mn) mn = need[i]; }
  if (mn >= 1) return Float64Array.from(x);
  const g = Float64Array.from(need);
  for (let i = n - 2; i >= 0; i--) g[i] = Math.min(g[i], g[i + 1] + (1 - g[i + 1]) / attack);
  const a = Math.exp(-1 / release), out = new Float64Array(n);
  let cur = 1;
  for (let i = 0; i < n; i++) {
    const v = g[i];
    cur = v < cur ? v : a * cur + (1 - a) * v;
    out[i] = x[i] * Math.min(cur, need[i]);
  }
  return out;
}

/**
 * Conta os estouros da gaussiana (soma dos 3 primeiros termos passa de 16 bits e da a volta) ao tocar `decoded`
 * (saida de decodeBrr, escala dobrada) no pitch dado. Mesma conta de dsp_model.voice().
 */
export function gaussOverflows(decoded, pitch) {
  const n = decoded.length, nout = Math.floor(((n - 1) * 4096) / Math.max(1, pitch));
  const s = (i) => (i < 3 ? 0 : i - 3 < n ? decoded[i - 3] : 0);
  let over = 0, cnt = 0;
  for (let k = 0; k < nout; k++, cnt += pitch) {
    const pos = cnt >> 12;
    if (pos + 3 >= n + 3) break;
    const off = (cnt >> 4) & 255;
    const a = ((GAUSS[255 - off] * s(pos)) >> 11) + ((GAUSS[511 - off] * s(pos + 1)) >> 11) + ((GAUSS[256 + off] * s(pos + 2)) >> 11);
    if (a < -32768 || a > 32767) over++;
  }
  return over;
}

// ---------------------------------------------------------------- loudness (BS.1770-4, igual a loudness.py da skill snes-musica)
function biquad(b, a, x) {
  const y = new Float64Array(x.length);
  let x1 = 0, x2 = 0, y1 = 0, y2 = 0;
  for (let i = 0; i < x.length; i++) {
    const v = b[0] * x[i] + b[1] * x1 + b[2] * x2 - a[1] * y1 - a[2] * y2;
    x2 = x1; x1 = x[i]; y2 = y1; y1 = v; y[i] = v;
  }
  return y;
}
function kWeight(x, fs) {
  let G = 4.0, Q = 1 / Math.SQRT2, fc = 1500.0;
  const A = 10 ** (G / 40); let w = (2 * Math.PI * fc) / fs, c = Math.cos(w), s = Math.sin(w), al = s / (2 * Q);
  const sa = 2 * Math.sqrt(A) * al;
  let b = [A * ((A + 1) + (A - 1) * c + sa), -2 * A * ((A - 1) + (A + 1) * c), A * ((A + 1) + (A - 1) * c - sa)];
  let a = [(A + 1) - (A - 1) * c + sa, 2 * ((A - 1) - (A + 1) * c), (A + 1) - (A - 1) * c - sa];
  b = b.map((v) => v / a[0]); a = [1, a[1] / a[0], a[2] / a[0]];
  const y = biquad(b, a, x);
  Q = 0.5; fc = 38.0; w = (2 * Math.PI * fc) / fs; c = Math.cos(w); s = Math.sin(w); al = s / (2 * Q);
  b = [(1 + c) / 2, -(1 + c), (1 + c) / 2]; a = [1 + al, -2 * c, 1 - al];
  b = b.map((v) => v / a[0]); a = [1, a[1] / a[0], a[2] / a[0]];
  return biquad(b, a, y);
}
/** Loudness integrado (LUFS) de um sinal mono na escala int16. -Infinity se curto demais ou silencio. */
export function lufs(x, fs) {
  const y = kWeight(Float64Array.from(x, (v) => v / 32768), fs);
  const n = Math.floor(0.4 * fs), hop = Math.floor(0.1 * fs);
  if (y.length < n) return -Infinity;
  const pre = new Float64Array(y.length + 1);
  for (let i = 0; i < y.length; i++) pre[i + 1] = pre[i] + y[i] * y[i];
  const z = [];
  for (let i = 0; i + n <= y.length; i += hop) z.push((pre[i + n] - pre[i]) / n);
  const L = (m) => -0.691 + 10 * Math.log10(Math.max(m, 1e-12));
  const z1 = z.filter((m) => L(m) > -70);
  if (!z1.length) return -Infinity;
  const rel = L(z1.reduce((a, b) => a + b, 0) / z1.length) - 10;
  const z2 = z.filter((m) => L(m) > -70 && L(m) > rel);
  return L(z2.reduce((a, b) => a + b, 0) / z2.length);
}
