import { test } from "node:test";
import assert from "node:assert/strict";
import { resample, limitPeak, peakOf, gaussOverflows, mixToMono } from "../../web/js/dsp.js";
import { applyFir, PREEMPH } from "../../web/js/preemph.js";
import { encodeBrr, decodeBrr } from "../../web/js/brr.js";
import { fit, PITCHES, rateOf, brrBytes, trackCost, budgetOf } from "../../web/js/fit.js";
import { spectrum, fft, bars16 } from "../../web/js/spectrum.js";
import { parseId3, displayTitle } from "../../web/js/id3.js";

const sine = (f, fs, n, a = 20000) => Float64Array.from({ length: n }, (_, i) => a * Math.sin((2 * Math.PI * f * i) / fs));
function snr(ref, t, skip) { let n = 0, s = 0; for (let i = skip; i < ref.length - skip; i++) { n += (ref[i] - t[i]) ** 2; s += ref[i] ** 2; } return 10 * Math.log10(s / n); }
const rms = (x, a, b) => { let s = 0; for (let i = a; i < b; i++) s += x[i] ** 2; return Math.sqrt(s / (b - a)); };

test("reamostragem 32k -> 12k de um seno 1 kHz: SNR > 40 dB (igual ao autoteste do brr.py)", () => {
  const y = resample(sine(1000, 32000, 8000), 32000, 12000);
  const ideal = sine(1000, 12000, y.length);
  assert.ok(snr(ideal, y, 200) > 40);
});
test("44,1 kHz -> 8 kHz: seno 3 kHz nao aliasa (o 7 kHz, acima de Nyquist, some)", () => {
  const ok = resample(sine(3000, 44100, 44100), 44100, 8000);
  const alias = resample(sine(7000, 44100, 44100), 44100, 8000);       // 7 kHz > 4 kHz: deve ser cortado, nao dobrar para 1 kHz
  assert.ok(rms(ok, 500, 7000) > 0.9 * 20000 / Math.SQRT2 * 0.9);
  assert.ok(rms(alias, 500, 7000) < 0.01 * 20000, "alias a menos de -66 dB");
});
test("limitador: pico <= L, sinal baixo passa intacto", () => {
  const x = new Float64Array(300); x.fill(40000, 100, 110);
  assert.ok(peakOf(limitPeak(x, 32000)) <= 32000.5);
  const baixo = sine(440, 32000, 2000, 10000);
  assert.deepEqual(limitPeak(baixo, 32000), baixo);
});
test("pre-enfase: ganho DC 1 e levanta os agudos", () => {
  for (const h of [PREEMPH.soft, PREEMPH.strong]) assert.ok(Math.abs(h.reduce((a, b) => a + b) - 1) < 1e-6);
  const grave = applyFir(sine(200, 16000, 4000), PREEMPH.strong), agudo = applyFir(sine(5000, 16000, 4000), PREEMPH.strong);
  assert.ok(rms(grave, 100, 3900) / rms(sine(200, 16000, 4000), 100, 3900) < 1.05);
  assert.ok(rms(agudo, 100, 3900) / rms(sine(5000, 16000, 4000), 100, 3900) > 1.5);
});
test("estouro da gaussiana: 3 amostras seguidas em -32768 estouram; musica comum nao", () => {
  const ruim = new Int16Array(64).fill(-32768);
  assert.ok(gaussOverflows(ruim, 0x1000) > 0);
  const dec = decodeBrr(encodeBrr(sine(1000, 32000, 3200, 12000)));
  assert.equal(gaussOverflows(dec, 0x1000), 0);
});
test("mixToMono faz a media dos canais na escala int16", () => {
  const m = mixToMono([Float32Array.from([1, 0.5]), Float32Array.from([0, 0.5])]);
  assert.deepEqual(Array.from(m), [16384, 16384]);
});

const m4 = { dataStart: 0x10000, romSize: 4 << 20 }, B4 = budgetOf(m4);
test("fit: 3 min a 32 kHz, 5 min a 22 kHz (D10); piso automatico de 8 kHz; 30 faixas de 30 s", () => {
  assert.equal(fit([{ sec: 180 }], B4).pitches[0], 0x1000);
  assert.equal(fit([{ sec: 300 }], B4).pitches[0], 0xB00);                      // 32 kHz nao cabe: 22 kHz
  assert.equal(fit([{ sec: 400 }], B4).pitches[0], 0x800);                      // 22 tambem nao: 16 kHz
  assert.equal(fit([{ sec: 180, pitch: 0x400 }], B4).pitches[0], 0x400);       // taxa manual e respeitada
  assert.equal(fit([{ sec: 800 }], B4).pitches[0], 0x400);             // 13 min: 8 kHz
  assert.equal(fit([{ sec: 1000 }], B4), null);                         // 6 kHz caberia, mas nao entra no automatico
  assert.equal(fit([{ sec: 1000, pitch: 0x300 }], B4).pitches[0], 0x300);   // manual pode
  assert.deepEqual(fit([{ sec: 1000, pitch: 0x300 }], B4).warn, [0]);  // abaixo de 8 kHz: aviso
  assert.equal(fit(Array.from({ length: 30 }, () => ({ sec: 25 })), B4).base, 0x400);           // igualadas em 8 kHz (algumas sobem para 11)
});
test("fit: sem espectro libera ROM; faixa travada fica, as outras rebaixam; custo >= bytes reais", () => {
  const sem = fit([{ sec: 700 }, { sec: 100 }], B4, false), com = fit([{ sec: 700 }, { sec: 100 }], B4, true);
  assert.ok(sem.total < com.total);
  const lock = fit([{ sec: 250, pitch: 0x800 }, { sec: 300 }], B4);   // 250 s a 16 kHz = 2,25 MB; o resto rebaixa
  assert.equal(lock.pitches[0], 0x800);
  assert.ok(lock.pitches[1] < 0x800);
  assert.ok(trackCost(30, 0x800, false) >= brrBytes(30, 0x800));
  assert.equal(rateOf(0x580), 11000);
});

test("FFT acha o pico do seno; espectro: 8 bytes por quadro, 30 quadros/s, barra do tom alta", () => {
  const re = Float64Array.from({ length: 64 }, (_, i) => Math.sin((2 * Math.PI * 5 * i) / 64)), im = new Float64Array(64);
  fft(re, im);
  const mag = Array.from(re, (r, i) => Math.hypot(r, im[i]));
  assert.equal(mag.indexOf(Math.max(...mag.slice(0, 32))), 5);
  const sp = spectrum(sine(1000, 32000, 32000, 20000), 32000);        // 1 s
  assert.equal(sp.length, 30 * 8);
  const q = sp.subarray(15 * 8, 16 * 8), bars = [];
  for (const b of q) bars.push(b >> 4, b & 15);
  const top = bars.indexOf(Math.max(...bars));
  const hz = 40 * Math.pow(400, top / 16), hz2 = 40 * Math.pow(400, (top + 1) / 16);
  assert.ok(hz <= 1000 * 1.01 && 1000 <= hz2 * 1.01, `barra ${top} (${hz.toFixed(0)}-${hz2.toFixed(0)} Hz)`);
  assert.ok(Math.max(...bars) >= 13);
  const silencio = spectrum(new Float64Array(3200), 32000);
  assert.ok(silencio.every((v) => v === 0));
});

function id3(ver, frames) {
  const enc = (s, e) => e === 0 ? Uint8Array.from([0, ...Array.from(s, (c) => c.charCodeAt(0))]) :
    e === 1 ? Uint8Array.from([1, 0xFF, 0xFE, ...Array.from(s).flatMap((c) => [c.charCodeAt(0) & 255, c.charCodeAt(0) >> 8])]) :
    Uint8Array.from([3, ...new TextEncoder().encode(s)]);
  const parts = frames.map(([id, s, e]) => {
    const body = enc(s, e), n = body.length;
    const size = ver === 4 ? [(n >> 21) & 127, (n >> 14) & 127, (n >> 7) & 127, n & 127] : [(n >>> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255];
    return [...Array.from(id, (c) => c.charCodeAt(0)), ...size, 0, 0, ...body];
  }).flat();
  const t = parts.length + 20, ss = [(t >> 21) & 127, (t >> 14) & 127, (t >> 7) & 127, t & 127];
  return Uint8Array.from([0x49, 0x44, 0x33, ver, 0, 0, ...ss, ...parts, ...new Array(20).fill(0)]);
}
test("ID3: v2.3 Latin-1 e UTF-16, v2.4 UTF-8, sem tag -> nome do arquivo", () => {
  const a = parseId3(id3(3, [["TIT2", "Digitando", 0], ["TPE1", "Voce", 1], ["TALB", "Disco", 0]]));
  assert.deepEqual(a, { title: "Digitando", artist: "Voce", album: "Disco" });
  const b = parseId3(id3(4, [["TIT2", "Canção", 3], ["TPE1", "Ação", 3]]));
  assert.equal(b.title, "Canção"); assert.equal(b.artist, "Ação");
  assert.equal(displayTitle(b, "x.mp3"), "Ação - Canção");
  assert.equal(displayTitle(parseId3(new Uint8Array(100)), "meu som.final.mp3"), "meu som.final");
  assert.deepEqual(parseId3(new Uint8Array(3)), { title: "", artist: "", album: "" });
});

import { keyEveryFor, blocksPerSec } from "../../web/js/fit.js";
test("keyframes: bloco b % keyEvery == 0 usa so o filtro 0; sem keyEvery a saida e a de antes", () => {
  const x = Float64Array.from({ length: 16 * 300 }, (_, i) => 12000 * Math.sin(i * 0.05) + 3000 * Math.sin(i * 0.9));
  const kf = encodeBrr(x, undefined, 64), sem = encodeBrr(x);
  for (let b = 0; b < 300; b++) if (b % 64 === 0) assert.equal((kf[b * 9] >> 2) & 3, 0, `bloco ${b}`);
  assert.ok([...Array(300).keys()].some((b) => b % 64 && ((sem[b * 9] >> 2) & 3) !== 0));
  assert.deepEqual(encodeBrr(x, undefined, 0), sem);
  assert.deepEqual([0x300, 0x400, 0x580, 0x800, 0xB00, 0x1000].map(keyEveryFor), [128, 128, 256, 256, 512, 512]);
  assert.equal(blocksPerSec(0x800), 1000);
});

import { lufs } from "../../web/js/dsp.js";
import { processTrack, LUFS_TARGET, perceptualDb, autoPreemph } from "../../web/js/pipeline.js";
import { readWav } from "./wav.mjs";
test("LUFS do JS == loudness.py (musica30s -16,72; varredura -6,00)", () => {
  assert.ok(Math.abs(lufs(readWav("tests/fixtures/musica30s.wav").x, 32000) - -16.72) < 0.02);
  assert.ok(Math.abs(lufs(readWav("tests/fixtures/sweep.wav").x, 32000) - -6.0) < 0.02);
});
test("normalizacao por LUFS: faixas com 18 dB de diferenca saem no mesmo nivel; pre-enfase automatica", () => {
  const { x } = readWav("tests/fixtures/musica30s.wav");
  const alta = x.slice(0, 32000 * 8), baixa = alta.map((v) => v / 8);          // -18 dB
  const out = [alta, baixa].map((m) => processTrack(Float64Array.from(m), 32000, { pitch: 0x800, preemph: "off", normalize: true, spectrum: false }));
  const l = out.map((r) => lufs(decodeBrr(r.brr), 16000));
  assert.ok(Math.abs(l[0] - l[1]) < 0.5, `niveis ${l[0].toFixed(2)} e ${l[1].toFixed(2)}`);
  assert.ok(Math.abs(l[0] - (LUFS_TARGET + perceptualDb(16000))) < 1.5, `nivel ${l[0].toFixed(2)} perto do alvo`);
  assert.equal(autoPreemph(0x400), "strong"); assert.equal(autoPreemph(0x800), "strong"); assert.equal(autoPreemph(0xB00), "soft");
  assert.equal(processTrack(Float64Array.from(alta), 32000, { pitch: 0x1000, spectrum: false }).preemph, "soft");
});

test("fit: depois de igualar, sobe um degrau no maior numero de faixas que couber (as mais curtas primeiro)", () => {
  // 3 faixas: a 16 kHz cabem; a 22 kHz nao. Sobra espaco para subir as duas curtas, nao a longa.
  const tr = [{ sec: 300 }, { sec: 60 }, { sec: 40 }];
  const r = fit(tr, B4);
  assert.equal(r.base, 0x800);
  assert.deepEqual(r.pitches, [0x800, 0xB00, 0xB00]);
  assert.ok(r.total <= B4);
  // cabe todo mundo a 22 kHz: sobe tudo para 32 kHz se couber, senao a maior parte
  const r2 = fit([{ sec: 60 }, { sec: 60 }, { sec: 60 }], B4);
  assert.equal(r2.base, 0x1000); assert.deepEqual(r2.pitches, [0x1000, 0x1000, 0x1000]);
  // faixa travada nao sobe; a mais longa so sobe se couber
  const r3 = fit([{ sec: 300, pitch: 0x400 }, { sec: 200 }], B4);
  assert.equal(r3.pitches[0], 0x400);
  // o total nunca passa do orcamento e cada faixa sobe no maximo um degrau acima da base
  for (const n of [5, 12, 18]) {
    const many = Array.from({ length: n }, (_, i) => ({ sec: 10 + ((i * 37) % 60) }));
    const m = fit(many, B4);
    assert.ok(m.total <= B4);
    const ups = m.pitches.filter((q) => q !== m.base);
    assert.ok(ups.every((q) => q === PITCHES[PITCHES.indexOf(m.base) + 1]));
    // as que subiram sao as mais curtas
    const cut = Math.max(-1, ...m.pitches.map((q, i) => (q !== m.base ? many[i].sec : -1)));
    assert.ok(m.pitches.every((q, i) => q !== m.base || many[i].sec >= cut || cut < 0));
  }
});
