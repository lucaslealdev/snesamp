#!/usr/bin/env node
// Abre web/index.html?selftest num navegador headless (Chromium/Brave) via CDP, espera o resultado no DOM e o imprime.
// Uso: node tools/browser_selftest.mjs [caminho-do-navegador]   (padrao: brave-browser)
import { spawn } from "node:child_process";
import { resolve } from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const bin = process.argv[2] || process.env.HOME + "/.local/bin/brave-browser", port = 9300 + Math.floor(Math.random() * 500);
const PROFILE = mkdtempSync(join(tmpdir(), "snesamp-br-")), prof = PROFILE;
const br = spawn(bin, ["--headless=new", "--no-sandbox", "--disable-gpu", `--remote-debugging-port=${port}`, `--user-data-dir=${prof}`, "about:blank"], { stdio: "ignore" });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let ws, id = 0;
const pending = new Map(), logs = [];
const send = (method, params = {}) => new Promise((res) => { const i = ++id; pending.set(i, res); ws.send(JSON.stringify({ id: i, method, params })); });
try {
  let targets;
  for (let i = 0; i < 50; i++) { try { targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); break; } catch { await sleep(200); } }
  if (!targets) throw new Error("navegador nao iniciou");
  ws = new WebSocket(targets.find((t) => t.type === "page").webSocketDebuggerUrl);
  await new Promise((r) => (ws.onopen = r));
  ws.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.id && pending.has(m.id)) { pending.get(m.id)(m.result); pending.delete(m.id); }
    if (m.method === "Runtime.consoleAPICalled") logs.push("console." + m.params.type + ": " + m.params.args.map((a) => a.value ?? a.description).join(" "));
    if (m.method === "Runtime.exceptionThrown") logs.push("EXCECAO: " + (m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text));
  };
  await send("Runtime.enable");
  await send("Page.enable");
  await send("Page.navigate", { url: "file://" + resolve("web/index.html") + "?selftest" });
  let text = "";
  for (let i = 0; i < 300 && !text; i++) {
    await sleep(200);
    const r = await send("Runtime.evaluate", { expression: "document.querySelector('#selftest') && document.querySelector('#selftest').textContent" });
    text = r?.result?.value || "";
  }
  console.log(text || "SEM RESULTADO (tempo esgotado)");
  for (const l of logs) console.log(l);
  process.exitCode = text.startsWith("SELFTEST_OK") ? 0 : 1;
} finally { br.kill(); setTimeout(() => { try { rmSync(PROFILE, { recursive: true, force: true }); } catch {} process.exit(process.exitCode || 0); }, 300); }
