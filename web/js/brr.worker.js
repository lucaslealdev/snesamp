// Web Worker: converte uma faixa (PCM mono -> BRR + espectro). Mensagens:
//   entrada  {id, mono: Float32Array (escala [-1,1]), srcRate, opts: {pitch, preemph, normalize, spectrum}}
//   saida    {id, type: "progress", pct} | {id, type: "done", result} | {id, type: "error", message}
import { processTrack } from "./pipeline.js";

self.onmessage = (e) => {
  const { id, mono, srcRate, opts } = e.data;
  try {
    const x = new Float64Array(mono.length);
    for (let i = 0; i < x.length; i++) x[i] = mono[i] * 32768;
    let last = -1;
    const r = processTrack(x, srcRate, opts, (p) => {
      const pct = Math.floor(p * 100);
      if (pct !== last) { last = pct; self.postMessage({ id, type: "progress", pct }); }
    });
    self.postMessage({ id, type: "done", result: r }, [r.brr.buffer, r.spectrum.buffer]);
  } catch (err) {
    self.postMessage({ id, type: "error", message: String(err && err.message || err) });
  }
};
