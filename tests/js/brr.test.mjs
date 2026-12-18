import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { encodeBrr, decodeBrr, rint } from "../../web/js/brr.js";
import { readWav } from "./wav.mjs";

test("rint arredonda empates para o par (como np.rint)", () => {
  assert.deepEqual([0.5, 1.5, 2.5, -0.5, -1.5, 2.4, 2.6].map(rint), [0, 2, 2, 0, -2, 2, 3]);
});

// os .brr dos fixtures foram gerados por brr.py (limitador sem efeito: pico < 32000, mesma taxa)
for (const nome of ["sine1k", "sweep", "musica30s"]) {
  test(`BRR do JS == brr.py, byte a byte: ${nome}`, () => {
    const { x, fs } = readWav(`tests/fixtures/${nome}.wav`);
    assert.equal(fs, 32000);
    const js = encodeBrr(x);
    const py = readFileSync(`tests/fixtures/${nome}.brr`);
    assert.equal(js.length, py.length);
    let diff = -1;
    for (let i = 0; i < py.length; i++) if (js[i] !== py[i]) { diff = i; break; }
    assert.equal(diff, -1, `primeira diferenca no byte ${diff} (bloco ${Math.floor(diff / 9)})`);
  });
}

test("decodificador: a saida do codificador decodifica perto do original", () => {
  const { x } = readWav("tests/fixtures/sine1k.wav");
  const dec = decodeBrr(encodeBrr(x.subarray(0, 3200)));
  let n = 0, s = 0;
  for (let i = 0; i < 3200; i++) { n += (x[i] - dec[i]) ** 2; s += x[i] ** 2; }
  assert.ok(10 * Math.log10(s / n) > 40, "SNR > 40 dB");
});
