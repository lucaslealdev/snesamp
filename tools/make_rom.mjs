#!/usr/bin/env node
// Gerador de ROM em linha de comando (mesmo codigo do site). Decodifica com ffmpeg (so aqui; o site usa decodeAudioData).
// Uso: node tools/make_rom.mjs saida.sfc arq1.mp3 [arq2 ...] [--pitch 0x800 | --pitches 0x800,0x400,...] [--skip 2,5 (faixas puladas na playlist, indice a partir de 0)] [--preemph auto|off|soft|strong] [--normalize lufs|peak|off] [--no-spectrum] [--template build/hirom4.sfc --manifest build/manifest.json]
import { readFileSync, writeFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { basename } from "node:path";
import { processTrack } from "../web/js/pipeline.js";
import { buildRom } from "../web/js/rom.js";
import { fit, budgetOf, PITCHES, fmtRate } from "../web/js/fit.js";
import { parseId3, displayTitle } from "../web/js/id3.js";

const args = process.argv.slice(2), files = [], opt = { preemph: "auto", normalize: "lufs", spectrum: true, template: "build/hirom4.sfc", manifest: "build/manifest.json" };
// --size 8: usa o template ExHiROM de 8 MB (build/exhirom8.sfc + build/manifest8.json)
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--pitch") opt.pitch = Number(args[++i]);
  else if (args[i] === "--skip") opt.skip = args[++i].split(",").map(Number);
  else if (args[i] === "--pitches") opt.pitches = args[++i].split(",").map(Number);
  else if (args[i] === "--preemph") opt.preemph = args[++i];
  else if (args[i] === "--no-spectrum") opt.spectrum = false;
  else if (args[i] === "--normalize") opt.normalize = args[++i];
  else if (args[i] === "--size") { if (args[++i] === "8") { opt.template = "build/exhirom8.sfc"; opt.manifest = "build/manifest8.json"; } }
  else if (args[i] === "--template") opt.template = args[++i];
  else if (args[i] === "--manifest") opt.manifest = args[++i];
  else files.push(args[i]);
}
const out = files.shift();
if (!out || !files.length) { console.error("uso: make_rom.mjs saida.sfc arquivos... [--pitch N] [--preemph auto|off|soft|strong] [--normalize lufs|peak|off] [--no-spectrum]"); process.exit(2); }

const manifest = JSON.parse(readFileSync(opt.manifest, "utf8"));
const tpl = { bytes: new Uint8Array(readFileSync(opt.template)), manifest };

function decode(path) {                                   // PCM float32 estereo na taxa de origem (ffmpeg faz a conversao)
  const probe = JSON.parse(execFileSync("ffprobe", ["-v", "error", "-select_streams", "a:0", "-show_entries", "stream=sample_rate", "-of", "json", path]).toString());
  const rate = Number(probe.streams[0].sample_rate);
  const raw = execFileSync("ffmpeg", ["-v", "error", "-i", path, "-f", "f32le", "-ac", "2", "-ar", String(rate), "-"], { maxBuffer: 1 << 30 });
  const f = new Float32Array(raw.buffer, raw.byteOffset, raw.length / 4);
  const mono = new Float64Array(f.length / 2);
  for (let i = 0; i < mono.length; i++) mono[i] = ((f[2 * i] + f[2 * i + 1]) / 2) * 32768;
  return { mono, rate };
}

const inputs = files.map((p) => {
  const d = decode(p), tags = parseId3(new Uint8Array(readFileSync(p).subarray(0, 1 << 16)));
  return { ...d, title: displayTitle(tags, basename(p)), sec: d.mono.length / d.rate };
});
const req = inputs.map((t) => ({ sec: t.sec }));
const budget = budgetOf(manifest, req, opt.spectrum);
const plan = opt.pitches ? { pitches: inputs.map((_, i) => opt.pitches[i % opt.pitches.length]) } : opt.pitch ? { pitches: inputs.map(() => opt.pitch) } : fit(req, budget, opt.spectrum);
if (!plan) { console.error("nem 8 kHz cabe: remova faixas, use --size 8 ou force uma taxa menor com --pitches"); process.exit(1); }
const tracks = inputs.map((t, i) => {
  const r = processTrack(t.mono, t.rate, { pitch: plan.pitches[i], preemph: opt.preemph, normalize: opt.normalize, spectrum: opt.spectrum }, () => {});
  console.log(`${t.title}: ${fmtRate(r.pitch)}, ${(r.brr.length / 1024).toFixed(0)} KB de BRR, pre-enfase ${r.preemph}, ${r.normalize === "lufs" ? `${r.lufsIn.toFixed(1)} LUFS ${r.gainDb >= 0 ? "+" : ""}${r.gainDb.toFixed(1)} dB` : r.normalize}, limite ${r.limit}, estouros ${r.gaussOverflows}`);
  return { flags: opt.skip && opt.skip.includes(i) ? 1 : 0, title: t.title, brr: r.brr, spectrum: r.spectrum, pitch: r.pitch, keyEvery: r.keyEvery, durationS: r.durationS };
});
const rom = buildRom(tpl, tracks);
writeFileSync(out, rom);
console.log(`${out}: ${rom.length >> 20} MB, ${tracks.length} faixa(s)`);
