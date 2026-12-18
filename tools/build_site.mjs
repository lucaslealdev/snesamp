#!/usr/bin/env node
// Empacota o site em UM script classico (web/dist/site.js): abre por file:// (modulos ES e workers por arquivo sao bloqueados la).
// Embute os templates da ROM e o codigo do worker (como texto, para Blob URL).
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname, resolve, relative } from "node:path";

// Uso: node tools/build_site.mjs pasta_build   (le hirom4.sfc/manifest.json e exhirom8.sfc/manifest8.json)
const dir = process.argv[2] || "build/site";
const variants = [["hirom4", "hirom4.sfc", "manifest.json"], ["exhirom8", "exhirom8.sfc", "manifest8.json"]];
// Embute so os bancos de 64 KB que nao sao todo $FF (codigo e tabelas no $C0; cabecalho e trampolins no $40 do ExHiROM).
function embed([name, romFile, manFile]) {
  const rom = readFileSync(`${dir}/${romFile}`), manifest = JSON.parse(readFileSync(`${dir}/${manFile}`, "utf8"));
  if (rom.length !== manifest.romSize) throw new Error(`${romFile}: tamanho != manifesto`);
  const chunks = [];
  for (let b = 0; b < rom.length; b += 0x10000) {
    const c = rom.subarray(b, b + 0x10000);
    if (c.some((v) => v !== 0xFF)) chunks.push([b, c.toString("base64")]);
  }
  if (chunks.length > 2) throw new Error(`${romFile}: dados em ${chunks.length} bancos (esperado <= 2)`);
  return `  ${name}: (() => {
    const bytes = new Uint8Array(${rom.length}).fill(0xFF);
    for (const [at, b64] of ${JSON.stringify(chunks)}) { const bin = atob(b64); for (let i = 0; i < bin.length; i++) bytes[at + i] = bin.charCodeAt(i); }
    return { bytes, manifest: ${JSON.stringify(manifest)} };
  })(),`;
}
// fonte alternativa (grossa, font8x8): mesmo formato da fonte do template; o site grava por cima se o usuario escolher
const fontAlt = readFileSync(`${dir}/font_alt.bin`).toString("base64");
const siteData = (workerSrc) => `export const TEMPLATES = {\n${variants.map(embed).join("\n")}\n};\nexport const FONT_ALT = Uint8Array.from(atob(${JSON.stringify(fontAlt)}), (c) => c.charCodeAt(0));\nexport const WORKER_SRC = ${JSON.stringify(workerSrc)};\n`;

function bundle(entry, virtual = {}) {
  const mods = new Map(), order = [];
  const load = (path) => {
    path = resolve(path);
    if (mods.has(path)) return mods.get(path);
    const src = virtual[path] ?? readFileSync(path, "utf8");
    const m = { path, id: mods.size, deps: [], exports: [], code: "" };
    mods.set(path, m);
    let code = src;
    code = code.replace(/^import\s*\{([^}]*)\}\s*from\s*"(\.[^"]+)";?[ \t]*$/gm, (_, names, from) => {
      const dep = load(resolve(dirname(path), from));
      return `const {${names.replace(/(\w+)\s+as\s+(\w+)/g, "$1: $2")}} = __m${dep.id};`;
    });
    code = code.replace(/^export\s+(async\s+)?(function|const|let|class)\s+(\w+)/gm, (_, a, kind, name) => { m.exports.push(name); return `${a || ""}${kind} ${name}`; });
    m.code = code;
    order.push(m);
    return m;
  };
  load(entry);
  return order.map((m) => `const __m${m.id} = (() => {\n${m.code}\n;return { ${m.exports.join(", ")} };\n})();`).join("\n");
}

const root = resolve("web/js");
const workerSrc = `(() => {\n${bundle(resolve(root, "brr.worker.js"))}\n})();`;
const site = `(() => {\n"use strict";\n${bundle(resolve(root, "app.js"), { [resolve(root, "site-data.js")]: siteData(workerSrc) })}\n})();\n`;
mkdirSync("web/dist", { recursive: true });
writeFileSync("web/dist/site.js", site);
console.log(`web/dist/site.js: ${(site.length / 1024).toFixed(0)} KB (templates ${variants.map((v) => v[0]).join(", ")})`);
