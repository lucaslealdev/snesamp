// Codificador e decodificador BRR (S-DSP do SNES). Porta bit a bit de scripts/brr.py (skill snes-musica), sem antevisao (look 0).
// Dominio "dobrado" do hardware: as amostras guardadas sao 16 bits (15 bits << 1); o historico p1/p2 e a saida decodificada.
// Qualquer divergencia em relacao ao brr.py e bug AQUI (tests/js/brr.test.mjs confere byte a byte).

const clamp16 = (v) => (v < -32768 ? -32768 : v > 32767 ? 32767 : v);
const wrap16 = (v) => ((v + 0x8000) & 0xffff) - 0x8000;     // (int16)(v): a volta do hardware

// arredonda para o inteiro mais proximo, empate para o par (np.rint)
export function rint(v) {
  const f = Math.floor(v), d = v - f;
  if (d < 0.5) return f;
  if (d > 0.5) return f + 1;
  return f % 2 === 0 ? f : f + 1;
}

function predict(f, p1, p2) {
  const q2 = p2 >> 1;
  switch (f) {
    case 0: return 0;
    case 1: return (p1 >> 1) + ((-p1) >> 5);
    case 2: return p1 - q2 + (q2 >> 4) + ((p1 * -3) >> 6);
    default: return p1 - q2 + ((p1 * -13) >> 7) + ((q2 * 3) >> 4);
  }
}

const NIB = new Int8Array(16), BEST_NIB = new Int8Array(16);

/** Numero de blocos BRR para n amostras. */
export const blocksFor = (n) => Math.ceil(n / 16);

/**
 * x: amostras na escala int16 (Float64Array/Float32Array/Array). Completa com zeros ate multiplo de 16.
 * Retorna Uint8Array com 9 bytes por bloco; o ultimo bloco tem END (sem LOOP). O 1o bloco usa so o filtro 0.
 * keyEvery > 0: todo bloco b com b % keyEvery == 0 usa so o filtro 0 (keyframe: nao depende do historico, e ponto de seek/retomada).
 * onProgress(frac) opcional.
 */
export function encodeBrr(x, onProgress, keyEvery = 0) {
  const nb = Math.max(1, blocksFor(x.length));
  const out = new Uint8Array(nb * 9);
  const t = new Float64Array(16);
  let p2 = 0, p1 = 0;
  for (let b = 0; b < nb; b++) {
    for (let k = 0; k < 16; k++) {
      const i = b * 16 + k;
      let v = i < x.length ? rint(x[i]) : 0;
      t[k] = v < -32768 ? -32768 : v > 32766 ? 32766 : v;       // np.clip(rint(x), -32768, 32766)
    }
    let bestErr = Infinity, bestF = 0, bestS = 0, bP1 = 0, bP2 = 0;
    const nf = b === 0 || (keyEvery > 0 && b % keyEvery === 0) ? 1 : 4;
    for (let f = 0; f < nf; f++) {
      for (let s = 0; s < 13; s++) {
        const step = (1 << s) / 2;
        let q1 = p1, q2 = p2, err = 0;
        for (let k = 0; k < 16; k++) {
          const pred = predict(f, q1, q2);
          const want = t[k] / 2 - pred;
          const r = want / step;
          let n0 = rint(r);
          n0 = n0 < -8 ? -8 : n0 > 7 ? 7 : n0;
          const d = r - n0;
          let n1 = n0 + (d > 0 ? 1 : d < 0 ? -1 : 0);
          n1 = n1 < -8 ? -8 : n1 > 7 ? 7 : n1;
          const o0 = wrap16(clamp16(((n0 << s) >> 1) + pred) * 2);
          const o1 = wrap16(clamp16(((n1 << s) >> 1) + pred) * 2);
          const e0 = (o0 - t[k]) * (o0 - t[k]), e1 = (o1 - t[k]) * (o1 - t[k]);
          let o, n;
          if (e1 < e0) { o = o1; n = n1; err += e1; } else { o = o0; n = n0; err += e0; }
          NIB[k] = n;
          q2 = q1; q1 = o;
        }
        if (err < bestErr) {
          bestErr = err; bestF = f; bestS = s; bP1 = q1; bP2 = q2;
          BEST_NIB.set(NIB);
        }
      }
    }
    const o = b * 9;
    out[o] = (bestS << 4) | (bestF << 2) | (b === nb - 1 ? 1 : 0);
    for (let j = 0; j < 8; j++) out[o + 1 + j] = ((BEST_NIB[2 * j] & 15) << 4) | (BEST_NIB[2 * j + 1] & 15);
    p1 = bP1; p2 = bP2;
    if (onProgress && (b & 0x3fff) === 0) onProgress(b / nb);
  }
  if (onProgress) onProgress(1);
  return out;
}

/** BRR -> Int16Array "dobrado" (como o buffer do DSP). Para na primeira vez que acha END. */
export function decodeBrr(data) {
  const out = [];
  let p2 = 0, p1 = 0;
  for (let b = 0; b * 9 < data.length; b++) {
    const h = data[b * 9], shift = h >> 4, filt = (h >> 2) & 3;
    for (let k = 0; k < 16; k++) {
      const byte = data[b * 9 + 1 + (k >> 1)];
      const nib = (k & 1) === 0 ? byte >> 4 : byte & 15;
      let s = nib & 8 ? nib - 16 : nib;
      s = (s << shift) >> 1;
      if (shift >= 13) s = nib & 8 ? -2048 : 0;
      s += predict(filt, p1, p2);
      s = wrap16(clamp16(s) * 2);
      out.push(s); p2 = p1; p1 = s;
    }
    if (h & 1) break;
  }
  return Int16Array.from(out);
}
