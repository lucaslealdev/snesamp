#!/usr/bin/env node
// Empacota o site em UM script classico (web/dist/site.js): abre por file:// (modulos ES e workers por arquivo sao bloqueados la).
// Embute o template da ROM (so o prefixo de 128 KB; o resto e $FF) e o codigo do worker (como texto, para Blob URL).
// Uso: node tools/build_site.mjs [template=build/site/hirom4.sfc] [manifest=build/site/manifest.json]
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname, resolve, relative } from "node:path";

const tplPath = process.argv[2] || "build/site/hirom4.sfc", manPath = process.argv[3] || "build/site/manifest.json";
const PREFIX = 0x20000;
const rom = readFileSync(tplPath), manifest = JSON.parse(readFileSync(manPath, "utf8"));
for (let i = PREFIX; i < rom.length; i++) if (rom[i] !== 0xFF) throw new Error(`template com dados em 0x${i.toString(16)}: so o prefixo de 128 KB pode ter conteudo`);
if (rom.length !== manifest.romSize) throw new Error("tamanho do template != manifesto");

const siteData = (workerSrc) => `export const TEMPLATES = {
  hirom4: (() => {
    const bin = atob(${JSON.stringify(rom.subarray(0, PREFIX).toString("base64"))});
    const bytes = new Uint8Array(${rom.length}).fill(0xFF);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return { bytes, manifest: ${JSON.stringify(manifest)} };
  })(),
};
export const WORKER_SRC = ${JSON.stringify(workerSrc)};
`;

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
console.log(`web/dist/site.js: ${(site.length / 1024).toFixed(0)} KB (template ${manifest.variant}, prefixo ${PREFIX >> 10} KB)`);
