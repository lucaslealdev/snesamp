#!/usr/bin/env node
// Gera os WAV da pagina A/B da etapa 8: o trecho passa pelo MESMO pipeline do site (web/js/pipeline.js: reamostragem,
// pre-enfase, normalizacao, limitador, BRR) e e tocado pelo modelo do S-DSP (dsp_model.py render: gaussiana, 32 kHz).
// Uso: node tools/ab_render.mjs entrada.mp3 pasta_saida INICIO_S DURACAO_S
import { execFileSync } from "node:child_process";
import { writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { processTrack, NORMALIZE_PEAK } from "../web/js/pipeline.js";

const [src, out, t0 = "40", dur = "25"] = process.argv.slice(2);
mkdirSync(out, { recursive: true });
const S = process.env.HOME + "/.claude/plugins/marketplaces/snes-skillset/plugins/snes-musica/skills/snes-musica/scripts";
const RATE = 44100;
const raw = execFileSync("ffmpeg", ["-v", "error", "-ss", t0, "-t", dur, "-i", src, "-f", "f32le", "-ac", "2", "-ar", String(RATE), "-"], { maxBuffer: 1 << 30 });
const f = new Float32Array(raw.buffer, raw.byteOffset, raw.length / 4);
const mono = new Float64Array(f.length / 2);
for (let i = 0; i < mono.length; i++) mono[i] = ((f[2 * i] + f[2 * i + 1]) / 2) * 32768;

function wav16(path, x, fs) {
  const b = Buffer.alloc(44 + x.length * 2);
  b.write("RIFF", 0); b.writeUInt32LE(36 + x.length * 2, 4); b.write("WAVEfmt ", 8); b.writeUInt32LE(16, 16);
  b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22); b.writeUInt32LE(fs, 24); b.writeUInt32LE(fs * 2, 28); b.writeUInt16LE(2, 32); b.writeUInt16LE(16, 34);
  b.write("data", 36); b.writeUInt32LE(x.length * 2, 40);
  for (let i = 0; i < x.length; i++) b.writeInt16LE(Math.max(-32768, Math.min(32767, Math.round(x[i]))), 44 + 2 * i);
  writeFileSync(path, b);
}
// referencia: o original em mono (o player e mono), no mesmo pico da normalizacao do pipeline
let pk = 0; for (const v of mono) pk = Math.max(pk, Math.abs(v));
wav16(join(out, "ref_original_mono.wav"), mono.map((v) => (v * NORMALIZE_PEAK) / pk), RATE);

const variants = process.env.VARIANTS ? JSON.parse(process.env.VARIANTS) : [];
for (const [pitch, pre] of variants) {
  const name = `p${pitch.toString(16)}_${pre}`;
  const r = processTrack(Float64Array.from(mono), RATE, { pitch, preemph: pre, normalize: true, spectrum: false });
  writeFileSync(join(out, name + ".brr"), r.brr);
  writeFileSync(join(out, name + ".brr.json"), JSON.stringify({ loop_block: null, taxa: r.rate, pitch }));
  execFileSync("python3", [`${S}/dsp_model.py`, "render", join(out, name + ".brr"), join(out, name + ".wav"), "--pitch", "0x" + pitch.toString(16)]);
  console.log(`${name}: ${r.rate} Hz, ${r.brr.length} B, limite ${r.limit}, estouros da gaussiana ${r.gaussOverflows}`);
}
