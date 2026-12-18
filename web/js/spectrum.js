// Espectro para a ROM: 30 quadros/s, 16 barras logaritmicas de 40 Hz a 16 kHz, 4 bits por barra => 8 bytes por quadro.
export function fft(re, im) {                         // radix-2 no lugar; N potencia de 2
  const n = re.length;
  for (let i = 1, j = 0; i < n; i++) {
    let bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) { [re[i], re[j]] = [re[j], re[i]]; [im[i], im[j]] = [im[j], im[i]]; }
  }
  for (let len = 2; len <= n; len <<= 1) {
    const ang = (-2 * Math.PI) / len, wr = Math.cos(ang), wi = Math.sin(ang);
    for (let i = 0; i < n; i += len) {
      let cr = 1, ci = 0;
      for (let k = 0; k < len / 2; k++) {
        const a = i + k, b = a + len / 2;
        const tr = re[b] * cr - im[b] * ci, ti = re[b] * ci + im[b] * cr;
        re[b] = re[a] - tr; im[b] = im[a] - ti;
        re[a] += tr; im[a] += ti;
        const t = cr * wr - ci * wi; ci = cr * wi + ci * wr; cr = t;
      }
    }
  }
}

const N = 1024;
const HANN = Float64Array.from({ length: N }, (_, i) => 0.5 - 0.5 * Math.cos((2 * Math.PI * i) / N));
const HANN_SUM = HANN.reduce((a, b) => a + b, 0);

/** mag: Float64Array(N/2) em fracao da escala cheia (seno de amplitude 1 -> 1). sr = taxa do audio. */
export function bars16(mag, sr) {
  const out = new Uint8Array(16), hz = (i) => 40 * Math.pow(16000 / 40, i / 16);
  for (let b = 0; b < 16; b++) {
    const lo = Math.floor(((hz(b) / sr) * 2) * mag.length);
    const hi = Math.max(lo + 1, Math.floor(((hz(b + 1) / sr) * 2) * mag.length));
    let m = 0;
    for (let k = lo; k < hi && k < mag.length; k++) m = Math.max(m, mag[k]);
    out[b] = Math.max(0, Math.min(15, Math.round(((20 * Math.log10(m + 1e-9) + 70) / 70) * 15)));
  }
  return out;
}
export const pack = (b) => Uint8Array.from({ length: 8 }, (_, i) => (b[2 * i] << 4) | b[2 * i + 1]);

/** x: audio ja reamostrado e processado (escala int16) na taxa sr. Retorna Uint8Array(8 * quadros). */
export function spectrum(x, sr, fps = 30) {
  const frames = Math.ceil((x.length / sr) * fps), out = new Uint8Array(frames * 8);
  const re = new Float64Array(N), im = new Float64Array(N), mag = new Float64Array(N / 2);
  for (let f = 0; f < frames; f++) {
    const c = Math.floor((f * sr) / fps), s0 = c - N / 2;     // janela centrada no instante do quadro
    for (let i = 0; i < N; i++) { const j = s0 + i; re[i] = (j >= 0 && j < x.length ? x[j] / 32768 : 0) * HANN[i]; im[i] = 0; }
    fft(re, im);
    for (let k = 0; k < N / 2; k++) mag[k] = (2 * Math.hypot(re[k], im[k])) / HANN_SUM;
    out.set(pack(bars16(mag, sr)), f * 8);
  }
  return out;
}
