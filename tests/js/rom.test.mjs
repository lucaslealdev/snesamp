import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { buildRom, readTracks, allocate, fixChecksum } from "../../web/js/rom.js";
import { budgetOf } from "../../web/js/fit.js";

const manifest = JSON.parse(readFileSync("build/manifest.json", "utf8"));
const tplBytes = new Uint8Array(readFileSync("build/hirom4.sfc"));
const tpl = { bytes: tplBytes, manifest };

const brr = (p) => new Uint8Array(readFileSync(`tests/fixtures/${p}.brr`));
function lcgBytes(n, seed) { const o = new Uint8Array(n); let s = seed; for (let i = 0; i < n; i++) { s = (s * 1103515245 + 12345) >>> 0; o[i] = s >>> 24; } return o; }

const tracks = [
  { title: "Musica 16k", brr: brr("musica30s_16k"), spectrum: lcgBytes(8 * 900, 1), pitch: 0x800, durationS: 30 },
  { title: "Seno", brr: brr("sine1k"), pitch: 0x1000, durationS: 10 },            // sem espectro
  { title: "Varredura com acentuação ç", brr: brr("sweep"), spectrum: lcgBytes(8 * 300, 2), pitch: 0x1000, durationS: 10 },
  { title: "Musica 8k", brr: brr("musica30s_8k"), spectrum: lcgBytes(8 * 900, 3), pitch: 0x400, durationS: 3725 },
];

test("ROM do JS == ROM do inject_table.py, byte a byte", () => {
  const dir = mkdtempSync(join(tmpdir(), "snesamp-"));
  const spec = tracks.map((t, i) => { if (!t.spectrum) return null; const p = join(dir, `s${i}.bin`); writeFileSync(p, t.spectrum); return p; });
  const names = ["musica30s_16k", "sine1k", "sweep", "musica30s_8k"];
  const js = [{}, {}, {}, {}].map((_, i) => ({ title: tracks[i].title, brr: join(process.cwd(), `tests/fixtures/${names[i]}.brr`),
    duration_s: tracks[i].durationS, pitch: tracks[i].pitch, ...(spec[i] ? { spectrum: spec[i] } : {}) }));
  writeFileSync(join(dir, "t.json"), JSON.stringify(js));
  execFileSync("python3", ["tools/inject_table.py", "build/hirom4.sfc", "build/manifest.json", join(dir, "t.json"), join(dir, "py.sfc")]);
  const py = new Uint8Array(readFileSync(join(dir, "py.sfc")));
  const rom = buildRom(tpl, tracks);
  assert.equal(rom.length, py.length);
  let d = -1;
  for (let i = 0; i < py.length; i++) if (rom[i] !== py[i]) { d = i; break; }
  assert.equal(d, -1, `primeira diferenca em 0x${d.toString(16)}`);
});

test("leitura de volta: blocos e espectro identicos, titulo com acentos Latin-1", () => {
  const rom = buildRom(tpl, tracks);
  const back = readTracks(rom, manifest);
  assert.equal(back.length, 4);
  back.forEach((b, i) => {
    assert.deepEqual(b.brr, tracks[i].brr);
    assert.deepEqual(b.spectrum, tracks[i].spectrum || new Uint8Array(0));
    assert.equal(b.pitch, tracks[i].pitch);
    assert.equal(b.durationS, tracks[i].durationS);
  });
  assert.equal(back[2].title, "Varredura com acentuação ç");
});

test("nenhum bloco cruza o fim de um banco; faixas comecam em multiplo de 9 no banco", () => {
  const plan = allocate(manifest, tracks);
  for (const p of plan) {
    assert.equal((p.start % 65536) % 9, 0);
    let pos = p.start;
    for (let b = 0; b < p.nBlocks; b++) {
      if (pos % 65536 > 65536 - 9) pos += 65536 - (pos % 65536);
      assert.ok((pos % 65536) + 9 <= 65536, "bloco cruza o banco");
      pos += 9;
    }
  }
});

test("checksum: soma dos bytes e complemento conferem, e o byte de cabecalho do tamanho bate", () => {
  const rom = buildRom(tpl, tracks);
  let s = 0; for (const v of rom) s = (s + v) & 0xFFFF;
  const h = manifest.headerOffset;
  const comp = rom[h + 0x1C] | (rom[h + 0x1D] << 8), sum = rom[h + 0x1E] | (rom[h + 0x1F] << 8);
  assert.equal(sum, s);
  assert.equal(comp ^ sum, 0xFFFF);
  assert.equal(1024 << rom[h + 0x17], rom.length);
});

test("ROM cheia e excesso de faixas dao erro", () => {
  const big = { title: "x", brr: new Uint8Array(9 * 7281 * 70), pitch: 0x1000, durationS: 1 };   // ~4,4 MB
  assert.throws(() => buildRom(tpl, [big]), /ROM cheia/);
  assert.throws(() => buildRom(tpl, new Array(100).fill({ title: "a", brr: new Uint8Array(9), pitch: 0x1000, durationS: 1 })), /no maximo/);
});

// ---------------------------------------------------------------- ExHiROM 8 MB (etapa 7)
const man8 = JSON.parse(readFileSync("build/manifest8.json", "utf8"));
const tpl8 = { bytes: new Uint8Array(readFileSync("build/exhirom8.sfc")), manifest: man8 };
const blocks = (n, seed) => { const b = lcgBytes(9 * n, seed); for (let i = 0; i < n; i++) b[i * 9] &= 0xFC; return b; };
// faixa 1: 3,5 MB; faixa 2 atravessa o fim do banco $FF (arquivo $400000) e continua em $41; faixa 3: espectro empurrado
const big = [
  { title: "Grande", brr: blocks(400000, 11), spectrum: lcgBytes(8 * 5000, 12), pitch: 0x1000, durationS: 200 },
  { title: "Atravessa FF->41", brr: blocks(60000, 13), spectrum: lcgBytes(8 * 1800, 14), pitch: 0x1000, durationS: 30 },
  { title: "Na 2a metade", brr: blocks(20000, 15), spectrum: lcgBytes(8 * 600, 16), pitch: 0x800, durationS: 20 },
];

test("ExHiROM: faixa atravessa $FF -> $41, o banco $40 (cabecalho) fica intacto, leitura de volta identica", () => {
  const rom = buildRom(tpl8, big);
  const plan = allocate(man8, big);
  const a1 = plan[1];
  assert.ok(a1.start < 0x400000 && a1.end > 0x410000, `faixa 2 de 0x${a1.start.toString(16)} a 0x${a1.end.toString(16)}`);
  for (let i = 0x400000; i < 0x410000; i++) if (i < 0x40FFDC || i >= 0x40FFE0) assert.equal(rom[i], tpl8.bytes[i], `banco $40 alterado em 0x${i.toString(16)}`);   // menos complemento/checksum
  const back = readTracks(rom, man8);
  back.forEach((b, i) => { assert.deepEqual(b.brr, big[i].brr, `BRR ${i}`); assert.deepEqual(b.spectrum, big[i].spectrum, `espectro ${i}`); });
  for (const p of plan) if (p.specStart) {
    const inFirst = p.specStart < 0x400000, end = p.specStart + 8 * p.specFrames;
    assert.ok(inFirst ? end <= 0x400000 : p.specStart >= 0x410000 && end <= 0x7E0000, "espectro cruza regiao");
  }
  assert.ok(plan.at(-1).end <= 0x7E0000);
  const h = man8.headerOffset;
  let s = 0; for (const v of rom) s = (s + v) & 0xFFFF;
  assert.equal(rom[h + 0x1E] | (rom[h + 0x1F] << 8), s);
  assert.equal(rom[h + 0x15], 0x35);
  assert.equal(1024 << rom[h + 0x17], rom.length);
});


test("ExHiROM: ROM do JS == ROM do inject_table.py, byte a byte", () => {
  const dir = mkdtempSync(join(tmpdir(), "snesamp-"));
  const js = big.map((t, i) => {
    writeFileSync(join(dir, `b${i}.brr`), t.brr); writeFileSync(join(dir, `s${i}.bin`), t.spectrum);
    return { title: t.title, brr: join(dir, `b${i}.brr`), spectrum: join(dir, `s${i}.bin`), duration_s: t.durationS, pitch: t.pitch };
  });
  writeFileSync(join(dir, "t.json"), JSON.stringify(js));
  execFileSync("python3", ["tools/inject_table.py", "build/exhirom8.sfc", "build/manifest8.json", join(dir, "t.json"), join(dir, "py.sfc")]);
  const py = new Uint8Array(readFileSync(join(dir, "py.sfc")));
  const rom = buildRom(tpl8, big);
  let d = -1;
  for (let i = 0; i < py.length; i++) if (rom[i] !== py[i]) { d = i; break; }
  assert.equal(d, -1, `primeira diferenca em 0x${d.toString(16)}`);
  rmSync(dir, { recursive: true, force: true });
});

test("ExHiROM: orcamento ~7,75 MB e 8 MB recusa o que passa disso", () => {
  const b = budgetOf(man8, [{ sec: 10 }], true);
  assert.ok(b > 7.7 * 1048576 && b < 7.8 * 1048576, `orcamento ${b}`);
  assert.throws(() => buildRom(tpl8, [{ title: "x", brr: new Uint8Array(9 * 7281 * 125), pitch: 0x1000, durationS: 1 }]), /ROM cheia/);
});

test("titulo: Latin-1 passa, o resto vira ?; fonte alternativa vai para manifest.fontOffset", () => {
  const rom = buildRom(tpl, [{ ...tracks[1], title: "Ação ✓ € ñ" }], undefined, { font: new Uint8Array(manifest.fontSize).fill(0xAB) });
  assert.equal(readTracks(rom, manifest)[0].title, "Ação ? ? ñ");
  assert.ok(rom.subarray(manifest.fontOffset, manifest.fontOffset + manifest.fontSize).every((v) => v === 0xAB));
  assert.throws(() => buildRom(tpl, [tracks[1]], undefined, { font: new Uint8Array(10) }), /tamanho errado/);
});
