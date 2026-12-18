// Pre-enfase: FIR de 15 taps, fase linear, que compensa a perda de agudos da interpolacao gaussiana do DSP.
// Tabelas de dsp_model.py preemph_fir(max_db = 4 e 9). A resposta da gaussiana, em funcao da frequencia relativa a taxa da
// amostra, nao depende do pitch: a mesma tabela serve para todas as taxas. O ganho em DC e 1.
export const PREEMPH = {
  off: null,
  soft: [4.8748e-05, -0.001149903, -0.000962496, 0.008399762, 0.008349734, -0.046641131, -0.148114578, 1.360139726,
    -0.148114578, -0.046641131, 0.008349734, 0.008399762, -0.000962496, -0.001149903, 4.8748e-05],
  strong: [-0.000435583, -0.000236732, 0.00778285, -0.023420842, 0.023992171, 0.070953379, -0.476572812, 1.795875137,
    -0.476572812, 0.070953379, 0.023992171, -0.023420842, 0.00778285, -0.000236732, -0.000435583],
};

/** Convolucao com o FIR, alinhada (atraso de grupo compensado), mesmo tamanho da entrada. */
export function applyFir(x, h) {
  if (!h) return x;
  const n = x.length, d = h.length >> 1, y = new Float64Array(n);
  for (let i = 0; i < n; i++) {
    let a = 0;
    for (let k = 0; k < h.length; k++) {
      const j = i + d - k;
      if (j >= 0 && j < n) a += x[j] * h[k];
    }
    y[i] = a;
  }
  return y;
}
