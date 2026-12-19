#!/usr/bin/env node
// Capturas do site em um navegador headless (CDP), em tres estados: vazio, com arquivos e ROM pronta.
// Uso: node tools/browser_shot.mjs pasta_saida arq1.mp3 [arq2 ...]
import { spawn } from "node:child_process";
import { resolve, join } from "node:path";
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";

const [outDir, ...files] = process.argv.slice(2);
if (!outDir || !files.length) { console.error("uso: browser_shot.mjs pasta arquivos..."); process.exit(2); }
mkdirSync(outDir, { recursive: true });
const PROFILE = mkdtempSync(join(tmpdir(), "snesamp-br-"));
const bin = process.env.BROWSER || process.env.HOME + "/.local/bin/brave-browser", port = 9300 + Math.floor(Math.random() * 500);
const br = spawn(bin, ["--headless=new", "--no-sandbox", "--disable-gpu", `--remote-debugging-port=${port}`, `--user-data-dir=${PROFILE}`, "about:blank"], { stdio: "ignore" });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let ws, id = 0;
const pending = new Map();
const send = (method, params = {}) => new Promise((res) => { const i = ++id; pending.set(i, res); ws.send(JSON.stringify({ id: i, method, params })); });
const ev = async (expr, awaitPromise = false) => (await send("Runtime.evaluate", { expression: expr, awaitPromise, returnByValue: true }))?.result?.value;
async function until(expr, what, secs = 120) { for (let i = 0; i < secs * 5; i++) { if (await ev(expr)) return; await sleep(200); } throw new Error("tempo esgotado: " + what); }
async function shot(name) {
  const r = await send("Page.captureScreenshot", { format: "png" });
  writeFileSync(join(outDir, name + ".png"), Buffer.from(r.data, "base64"));
  console.log("captura", name);
}
try {
  let targets;
  for (let i = 0; i < 50; i++) { try { targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); break; } catch { await sleep(200); } }
  ws = new WebSocket(targets.find((t) => t.type === "page").webSocketDebuggerUrl);
  await new Promise((r) => (ws.onopen = r));
  ws.onmessage = (e) => { const m = JSON.parse(e.data); if (m.id && pending.has(m.id)) { pending.get(m.id)(m.result); pending.delete(m.id); } };
  await send("Runtime.enable"); await send("Page.enable"); await send("DOM.enable");
  await send("Emulation.setDeviceMetricsOverride", { width: Number(process.env.W || 1000), height: Number(process.env.H || 1500), deviceScaleFactor: 1, mobile: process.env.MOBILE === "1" });
  await send("Page.navigate", { url: "file://" + resolve("web/index.html") });
  await until("document.readyState === 'complete' && document.querySelector('#files')", "pagina");
  await shot("1-vazio");
  // clicar no botao desabilitado explica o motivo
  await ev("document.querySelector('#generate').click()");
  await ev("document.querySelector('#download').click()");
  await sleep(150);
  console.log("motivo:", await ev("document.querySelector('#why').textContent"));
  await shot("2-clique-desabilitado");
  const doc = await send("DOM.getDocument");
  const inp = await send("DOM.querySelector", { nodeId: doc.root.nodeId, selector: "#files" });
  await send("DOM.setFileInputFiles", { files: files.map((f) => resolve(f)), nodeId: inp.nodeId });
  await sleep(60);
  console.log("logo apos soltar:", await ev("JSON.stringify([...document.querySelectorAll('#list li')].map(li => li.querySelector('.status').textContent))"));
  await shot("2b-na-fila");
  await until("document.querySelectorAll('#list li').length === " + files.length + " && document.querySelector('#generate').getAttribute('aria-disabled') === 'false'", "decodificacao");
  await sleep(300);
  await shot("3-com-arquivos");
  await ev("document.querySelector('#generate').click()");
  await sleep(250);
  await shot("4-gerando");
  await until("document.querySelector('#download').getAttribute('aria-disabled') === 'false'", "geracao", 300);
  await sleep(300);
  await shot("5-pronto");
  // remover uma faixa: colapsa e mostra o aviso de desfazer
  await ev("document.querySelector('#list li button[aria-label^=Remover]').click()");
  await sleep(120);
  await shot("6-removida-desfazer");
  await sleep(500);
  console.log("apos remover: download aria-disabled =", await ev("document.querySelector('#download').getAttribute('aria-disabled')"), "| log:", await ev("document.querySelector('#log').textContent"));
  await shot("7-apos-remover");
  // estilo: user-select e cursores dos clicaveis
  console.log(await ev(`JSON.stringify(['button','a.btn','label.drop','select'].map(s => { const e = document.querySelector(s); const c = getComputedStyle(e); return [s, c.userSelect, c.cursor]; }))`));
  console.log("download desabilitado inicialmente e display do #download:", await ev("getComputedStyle(document.querySelector('#download')).display"));
} catch (e) { console.error("FALHOU:", e.message); process.exitCode = 1; } finally {
  br.kill();
  setTimeout(() => { try { rmSync(PROFILE, { recursive: true, force: true }); } catch {} process.exit(process.exitCode || 0); }, 300);
}
