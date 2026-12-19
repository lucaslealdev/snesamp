#!/usr/bin/env node
// Usa o site de verdade num navegador headless (CDP): escolhe arquivos, espera a decodificacao, gera e baixa a ROM.
// Uso: node tools/browser_generate.mjs saida.sfc arq1.mp3 [arq2 ...]   (BROWSER=caminho para trocar o navegador; SIZE=8 para 8 MB)
import { spawn } from "node:child_process";
import { resolve, join } from "node:path";
import { mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";

const [out, ...files] = process.argv.slice(2);
if (!out || !files.length) { console.error("uso: browser_generate.mjs saida.sfc arquivos..."); process.exit(2); }
const PROFILE = mkdtempSync(join(tmpdir(), "snesamp-br-"));
const bin = process.env.BROWSER || process.env.HOME + "/.local/bin/brave-browser", port = 9300 + Math.floor(Math.random() * 500);
const br = spawn(bin, ["--headless=new", "--no-sandbox", "--disable-gpu", `--remote-debugging-port=${port}`, `--user-data-dir=${PROFILE}`, "about:blank"], { stdio: "ignore" });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let ws, id = 0;
const pending = new Map(), logs = [];
const send = (method, params = {}) => new Promise((res) => { const i = ++id; pending.set(i, res); ws.send(JSON.stringify({ id: i, method, params })); });
const ev = async (expr, awaitPromise = false) => (await send("Runtime.evaluate", { expression: expr, awaitPromise, returnByValue: true }))?.result?.value;
async function until(expr, what, secs = 120) {
  for (let i = 0; i < secs * 5; i++) { if (await ev(expr)) return; await sleep(200); }
  throw new Error("tempo esgotado esperando: " + what);
}
try {
  let targets;
  for (let i = 0; i < 50; i++) { try { targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); break; } catch { await sleep(200); } }
  ws = new WebSocket(targets.find((t) => t.type === "page").webSocketDebuggerUrl);
  await new Promise((r) => (ws.onopen = r));
  ws.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.id && pending.has(m.id)) { pending.get(m.id)(m.result); pending.delete(m.id); }
    if (m.method === "Runtime.exceptionThrown") logs.push("EXCECAO: " + (m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text));
  };
  await send("Runtime.enable"); await send("Page.enable"); await send("DOM.enable");
  await send("Page.navigate", { url: "file://" + resolve("web/index.html") });
  await until("document.readyState === 'complete' && document.querySelector('#files')", "pagina");
  const doc = await send("DOM.getDocument");
  const inp = await send("DOM.querySelector", { nodeId: doc.root.nodeId, selector: "#files" });
  if (process.env.FONT) await ev(`(() => { const s = document.querySelector('#font'); s.value = '${process.env.FONT}'; s.dispatchEvent(new Event('change')); })()`);
  if (process.env.SIZE === "8") await ev("(() => { const r = document.querySelector('input[name=size][value=exhirom8]'); r.checked = true; r.dispatchEvent(new Event('change')); return r.checked; })()");
  await send("DOM.setFileInputFiles", { files: files.map((f) => resolve(f)), nodeId: inp.nodeId });
  await until("document.querySelectorAll('#list li').length === " + files.length + " && document.querySelector('#generate').getAttribute('aria-disabled') === 'false'", "decodificacao");
  console.log("lista:", await ev("[...document.querySelectorAll('#list li')].map(li => li.querySelector('input').value + ' | ' + li.querySelector('.dur').textContent).join('\\n')"));
  console.log("medidor:", await ev("document.querySelector('#meter').textContent"));
  await ev("document.querySelector('#generate').click()");
  await until("document.querySelector('#download').getAttribute('aria-disabled') === 'false' || document.querySelector('#log').classList.contains('err')", "geracao", 300);
  console.log("log:", await ev("document.querySelector('#log').textContent"));
  const b64 = await ev(`fetch(document.querySelector('#download').href).then(r => r.arrayBuffer()).then(b => { const u = new Uint8Array(b); let s = ''; for (let i = 0; i < u.length; i += 32768) s += String.fromCharCode(...u.subarray(i, i + 32768)); return btoa(s); })`, true);
  writeFileSync(out, Buffer.from(b64, "base64"));
  console.log("gravado", out);
  for (const l of logs) console.log(l);
} catch (e) { console.error("FALHOU:", e.message); for (const l of logs) console.error(l); process.exitCode = 1; } finally { br.kill(); setTimeout(() => { try { rmSync(PROFILE, { recursive: true, force: true }); } catch {} process.exit(process.exitCode || 0); }, 300); }
