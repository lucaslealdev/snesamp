// Interface do gerador: arquivos -> lista -> orcamento -> ROM. Tudo local; nenhum dado sai do navegador.
import { mixToMono } from "./dsp.js";
import { fit, budgetOf, PITCHES, rateOf, fmtRate, minutes, trackCost, WARN_BELOW_PITCH } from "./fit.js";
import { parseId3, displayTitle } from "./id3.js";
import { buildRom, titleBytes } from "./rom.js";
import { TEMPLATES, WORKER_SRC, FONT_ALT } from "./site-data.js";

const $ = (s) => document.querySelector(s);
const state = { items: [], size: "hirom4", nextId: 1, busy: false };
const fmtMB = (b) => (b / 1048576).toFixed(2).replace(".", ",") + " MB";
const fmtTime = (s) => `${Math.floor(s / 60)}:${String(Math.round(s % 60)).padStart(2, "0")}`;

let audioCtx;
async function decodeFile(file) {
  const buf = await file.arrayBuffer();
  const tags = parseId3(new Uint8Array(buf, 0, Math.min(buf.length || buf.byteLength, 1 << 16)));
  audioCtx = audioCtx || new (window.AudioContext || window.webkitAudioContext)();
  const ab = await audioCtx.decodeAudioData(buf.slice(0));
  const chans = Array.from({ length: ab.numberOfChannels }, (_, c) => ab.getChannelData(c));
  const mono = Float32Array.from(mixToMono(chans), (v) => v / 32768);
  return { mono, rate: ab.sampleRate, sec: ab.duration, title: displayTitle(tags, file.name) };
}

// Todos os arquivos entram na lista na hora, como "na fila"; uma fila unica os decodifica um por vez, na ordem
// (varias soltas seguidas so aumentam a fila). Item removido antes da vez e pulado.
const decodeQueue = [];
let decoding = false;
function addFiles(files) {
  for (const file of files) {
    const it = { id: state.nextId++, name: file.name, title: file.name, status: "na fila", queued: true, pitch: 0, sec: 0 };
    state.items.push(it);
    decodeQueue.push({ it, file });
  }
  render();
  runDecodeQueue();
}
async function runDecodeQueue() {
  if (decoding) return;
  decoding = true;
  try {
    while (decodeQueue.length) {
      const { it, file } = decodeQueue.shift();
      if (!state.items.includes(it)) continue;
      it.queued = false;
      it.status = "decodificando...";
      render();
      try {
        const d = await decodeFile(file);
        Object.assign(it, { mono: d.mono, rate: d.rate, sec: d.sec, title: d.title, status: "" });
      } catch (e) {
        it.status = `Não foi possível abrir "${file.name}". Use um arquivo MP3, OGG, WAV, FLAC ou M4A que o navegador consiga tocar, ou converta-o antes. Remova esta linha para continuar.`;
        it.failed = true;
      }
      render();
    }
  } finally { decoding = false; }
}

function plan() {
  const ok = state.items.filter((i) => i.mono);
  const tpl = TEMPLATES[state.size];
  const req = ok.map((i) => ({ sec: i.sec, pitch: i.pitch || 0 }));
  const budget = budgetOf(tpl.manifest, req, $("#spectrum").checked);
  const f = fit(req, budget, $("#spectrum").checked);
  return { ok, budget, fit: f, tpl };
}

const sigNow = () => JSON.stringify([state.items.map((i) => [i.id, i.title, i.pitch]), state.size, $("#font").value, $("#preemph").value, $("#normalize").checked, $("#spectrum").checked]);

function render() {
  if (state.builtSig && !state.busy && state.builtSig !== sigNow()) {
    state.builtSig = null;
    setDownload(null);
    $("#log").className = "";
    $("#log").textContent = "A lista ou as opções mudaram: gere a ROM de novo para baixar a versão atualizada.";
  }
  const list = $("#list");
  list.textContent = "";
  const p = plan();
  state.items.forEach((it, idx) => {
    const li = document.createElement("li");
    li.draggable = !state.busy;
    li.dataset.idx = idx;
    const okIdx = p.ok.indexOf(it);
    const pitchNow = p.fit && okIdx >= 0 ? p.fit.pitches[okIdx] : 0;
    const sel = document.createElement("select");
    sel.innerHTML = `<option value="0">auto${pitchNow ? " (" + fmtRate(pitchNow) + ")" : ""}</option>` +
      PITCHES.map((q) => `<option value="${q}" ${it.pitch === q ? "selected" : ""}>${fmtRate(q)}</option>`).join("");
    sel.onchange = () => { it.pitch = Number(sel.value); render(); };
    sel.disabled = !it.mono || state.busy;
    const title = document.createElement("input");
    title.type = "text"; title.setAttribute("aria-label", "Título na ROM");
    title.value = it.title; title.maxLength = 64; title.disabled = state.busy;
    title.oninput = () => { it.title = title.value; prev.textContent = "na ROM: " + new TextDecoder("latin1").decode(titleBytes(it.title).subarray(0, 28)).replace(/\0/g, ""); };
    const prev = document.createElement("small");
    prev.textContent = "na ROM: " + new TextDecoder("latin1").decode(titleBytes(it.title).subarray(0, 28)).replace(/\0/g, "");
    const info = document.createElement("span");
    info.className = "dur";
    info.textContent = it.mono ? fmtTime(it.sec) : "";
    const st = document.createElement("small");
    st.className = "status"; st.textContent = it.status || "";
    if (it.queued) li.classList.add("queued");
    else if (!it.mono && !it.failed) li.classList.add("decoding");
    if (it.failed) st.classList.add("err");
    if (pitchNow && pitchNow < WARN_BELOW_PITCH) st.textContent = (st.textContent + " taxa baixa: som abafado").trim();
    const up = btn("↑", () => move(idx, -1)), down = btn("↓", () => move(idx, 1)), del = btn("✕", () => removeItem(it, li));
    up.setAttribute("aria-label", "Subir"); down.setAttribute("aria-label", "Descer"); del.setAttribute("aria-label", "Remover " + it.title);
    up.title = "Subir"; down.title = "Descer"; del.title = "Remover";
    for (const b of [up, down, del]) b.disabled = state.busy;
    const num = document.createElement("b"); num.className = "row-num"; num.textContent = String(idx + 1).padStart(2, "0");
    li.append(num, title, info, sel, up, down, del, prev, st);
    if (it.progress != null) { const pr = document.createElement("progress"); pr.max = 100; pr.value = it.progress; li.append(pr); }
    li.ondragstart = (e) => e.dataTransfer.setData("text/x-idx", String(idx));
    li.ondragover = (e) => { if (e.dataTransfer.types.includes("text/x-idx")) e.preventDefault(); };
    li.ondrop = (e) => { const from = Number(e.dataTransfer.getData("text/x-idx")); if (!Number.isNaN(from) && e.dataTransfer.types.includes("text/x-idx")) { e.preventDefault(); e.stopPropagation(); const [m] = state.items.splice(from, 1); state.items.splice(idx, 0, m); render(); } };
    list.append(li);
  });
  // medidor e botoes: o botao fica aria-disabled (continua recebendo o clique) e o motivo aparece ao lado
  const meter = $("#meter"), gen = $("#generate");
  const setMeter = (cls, text, frac) => {
    meter.className = cls;
    const bar = meter.querySelector(".bar");
    bar.hidden = frac == null;
    if (frac != null) bar.firstElementChild.style.width = Math.min(100, Math.max(0, frac * 100)).toFixed(1) + "%";
    meter.querySelector("p").textContent = text;
  };
  const why = whyNot(p);
  const pending = state.items.filter((i) => !i.mono && !i.failed).length;
  if (!p.ok.length && pending) {
    setMeter("", `Lendo ${pending} arquivo(s)... o medidor aparece quando o primeiro terminar.`);
  } else if (!p.ok.length) {
    setMeter("", "Nenhuma faixa ainda. Arraste MP3, OGG, WAV, FLAC ou M4A para a caixa acima; este medidor mostra quanto da ROM a sua música ocupa.");
  } else if (!p.fit) {
    setMeter("err", `Não cabe: ${minutes(p.ok.map((i) => ({ sec: i.sec }))).toFixed(1)} min nem a 8 kHz em ${fmtMB(p.budget)} (6 kHz só escolhendo a taxa na faixa, com perda de qualidade). Remova faixas${state.size === "hirom4" ? " ou escolha 8 MB" : ""}.`, 1);
  } else {
    const pct = (p.fit.total / p.budget) * 100;
    setMeter(p.fit.warn.length ? "warn" : "", `Música ${fmtMB(p.fit.total)} de ${fmtMB(p.budget)} livres na ROM de ${fmtMB(p.tpl.manifest.romSize)} (${pct.toFixed(0)}%) · ${minutes(p.ok.map((i) => ({ sec: i.sec }))).toFixed(1)} min · taxas: ${[...new Set(p.fit.pitches)].map(fmtRate).join(", ")}` +
      (p.fit.warn.length ? ` · aviso: ${p.fit.warn.length} faixa(s) abaixo de 8 kHz (som abafado)` : ""), pct / 100);
  }
  gen.setAttribute("aria-disabled", String(!!why));
  if (state.busy) gen.setAttribute("aria-busy", "true");
  else { gen.removeAttribute("aria-busy"); gen.style.removeProperty("--p"); gen.textContent = "Gerar ROM"; }
  $("#why").textContent = state.busy ? "" : why;
}

/** Motivo pelo qual "Gerar ROM" não está disponível (string vazia = disponivel). */
function whyNot(p) {
  if (state.busy) return "Gerando a ROM...";
  if (state.items.some((i) => !i.mono && !i.failed)) {
    const n = state.items.filter((i) => !i.mono && !i.failed).length;
    return `Aguarde: ${n} arquivo(s) ainda na fila ou decodificando.`;
  }
  if (state.items.some((i) => i.failed)) return "Remova (✕) os arquivos que não puderam ser abertos.";
  if (!p.ok.length) return "Adicione ao menos um arquivo de áudio.";
  if (!p.fit) return state.size === "hirom4" ? "As faixas não cabem: remova algumas ou escolha 8 MB." : "As faixas não cabem na ROM: remova algumas.";
  return "";
}
function flashWhy() { const w = $("#why"); w.classList.remove("flash"); void w.offsetWidth; w.classList.add("flash"); setTimeout(() => w.classList.remove("flash"), 900); }

// ---- avisos curtos com acao (desfazer)
function toast(msg, actionLabel, onAction, ms = 6000) {
  const el = document.createElement("div");
  el.className = "toast"; el.textContent = msg;
  let done = false;
  const close = () => { if (done) return; done = true; el.classList.add("out"); setTimeout(() => el.remove(), 120); };
  if (actionLabel) el.append(btn(actionLabel, () => { onAction(); close(); }));
  $("#toasts").append(el);
  setTimeout(close, ms);
}
function removeItem(it, li) {
  const idx = state.items.indexOf(it);
  li.style.height = li.offsetHeight + "px"; void li.offsetHeight;
  li.classList.add("leaving");
  setTimeout(() => { const i = state.items.indexOf(it); if (i >= 0) state.items.splice(i, 1); render(); }, 170);
  toast(`"${it.title}" removida.`, "Desfazer", () => { state.items.splice(Math.min(idx, state.items.length), 0, it); render(); });
}
function btn(t, fn) { const b = document.createElement("button"); b.type = "button"; b.textContent = t; b.onclick = fn; return b; }
function move(i, d) { const j = i + d; if (j < 0 || j >= state.items.length) return; [state.items[i], state.items[j]] = [state.items[j], state.items[i]]; render(); }

// ---- geracao
function runWorker(job) {
  return new Promise((resolve, reject) => {
    const w = job.worker;
    w.onmessage = (e) => {
      const m = e.data;
      if (m.type === "progress") job.onProgress(m.pct);
      else if (m.type === "done") resolve(m.result);
      else reject(new Error(m.message));
    };
    w.onerror = (e) => reject(new Error(e.message || "erro no worker"));
    w.postMessage({ id: job.id, mono: job.mono, srcRate: job.srcRate, opts: job.opts });
  });
}

function setDownload(url) {
  const a = $("#download");
  if (url) { a.href = url; a.download = state.size === "exhirom8" ? "snesamp-8mb.sfc" : "snesamp.sfc"; a.setAttribute("aria-disabled", "false"); }
  else { a.href = "#"; a.removeAttribute("download"); a.setAttribute("aria-disabled", "true"); }
}
function updateButtonProgress() {
  const ok = state.items.filter((i) => i.mono);
  const frac = ok.length ? ok.reduce((a, i) => a + (i.done ? 1 : (i.progress || 0) / 100), 0) / ok.length : 0;
  const gen = $("#generate");
  gen.style.setProperty("--p", frac.toFixed(3));
  gen.textContent = `Gerando... ${Math.round(frac * 100)}%`;
}

async function generate() {
  const p = plan();
  if (!p.fit) return;
  state.busy = true;
  setDownload(null); $("#log").textContent = ""; $("#log").className = "";
  state.items.forEach((i) => { i.done = false; });
  render(); updateButtonProgress();
  const ok = p.ok, results = new Array(ok.length);
  const blobUrl = URL.createObjectURL(new Blob([WORKER_SRC], { type: "text/javascript" }));
  const n = Math.max(1, Math.min(4, (navigator.hardwareConcurrency || 2) - 1, ok.length));
  const workers = Array.from({ length: n }, () => new Worker(blobUrl));
  let next = 0;
  const opts = { preemph: $("#preemph").value, normalize: $("#normalize").checked, spectrum: $("#spectrum").checked };
  try {
    await Promise.all(workers.map(async (w) => {
      while (next < ok.length) {
        const i = next++, it = ok[i];
        it.progress = 0; it.status = "codificando..."; render();
        const copy = it.mono.slice();                       // o worker recebe uma copia (a original fica para outra geracao)
        results[i] = await runWorker({ worker: w, id: i, mono: copy, srcRate: it.rate, opts: { ...opts, pitch: p.fit.pitches[i] },
          onProgress: (pct) => { it.progress = pct; const pr = document.querySelectorAll("#list li")[state.items.indexOf(it)]?.querySelector("progress"); if (pr) pr.value = pct; updateButtonProgress(); } });
        it.progress = null; it.done = true; it.status = `${fmtRate(results[i].pitch)}, ${(results[i].brr.length / 1024).toFixed(0)} KB`; render(); updateButtonProgress();
      }
    }));
    const tracks = ok.map((it, i) => ({ title: it.title, brr: results[i].brr, spectrum: results[i].spectrum, pitch: results[i].pitch, keyEvery: results[i].keyEvery, durationS: results[i].durationS }));
    const rom = buildRom(p.tpl, tracks, undefined, { font: $("#font").value === "classic" ? FONT_ALT : null });
    const url = URL.createObjectURL(new Blob([rom], { type: "application/octet-stream" }));
    setDownload(url);
    state.builtSig = sigNow();
    $("#log").textContent = `ROM pronta: ${fmtMB(rom.length)}, ${tracks.length} faixa(s). Teste em um emulador de SNES (Mesen2, bsnes).`;
  } catch (e) {
    $("#log").textContent = "Não foi possível gerar a ROM: " + (e && e.message || e) + ". Tente de novo; se repetir, remova a faixa mais longa ou reduza o número de faixas.";
    $("#log").className = "err";
  } finally {
    workers.forEach((w) => w.terminate());
    URL.revokeObjectURL(blobUrl);
    state.busy = false;
    state.items.forEach((i) => { i.progress = null; });
    render();
  }
}

// ---- eventos
const drop = $("#drop");
for (const ev of ["dragenter", "dragover"]) drop.addEventListener(ev, (e) => { if (e.dataTransfer.types.includes("Files")) { e.preventDefault(); drop.classList.add("over"); } });
for (const ev of ["dragleave", "drop"]) drop.addEventListener(ev, () => drop.classList.remove("over"));
drop.addEventListener("drop", (e) => { if (e.dataTransfer.files.length) { e.preventDefault(); addFiles([...e.dataTransfer.files]); } });
$("#files").addEventListener("change", (e) => { addFiles([...e.target.files]); e.target.value = ""; });
for (const id of ["#spectrum", "#preemph", "#normalize", "#font"]) $(id).addEventListener("change", render);
for (const r of document.querySelectorAll('input[name="size"]')) r.addEventListener("change", () => { state.size = document.querySelector('input[name="size"]:checked').value; $("#sizehint").hidden = state.size !== "exhirom8"; render(); });
$("#generate").addEventListener("click", () => {
  const why = whyNot(plan());
  if (why) { $("#why").textContent = why; flashWhy(); return; }
  generate();
});
$("#download").addEventListener("click", (e) => {
  if ($("#download").getAttribute("aria-disabled") === "true") {
    e.preventDefault();
    $("#why").textContent = "Ainda não há ROM para baixar: adicione as faixas e clique em Gerar ROM.";
    flashWhy();
  }
});
render();

// gancho de teste automatico (?selftest): gera uma ROM a partir de tons sinteticos, sem arquivos, e escreve o resultado no DOM
if (new URLSearchParams(location.search).has("selftest")) {
  (async () => {
    const out = $("#selftest");
    try {
      for (const f of [440, 880]) {
        const mono = Float32Array.from({ length: 44100 * 3 }, (_, i) => 0.5 * Math.sin((2 * Math.PI * f * i) / 44100));
        state.items.push({ id: state.nextId++, name: f + ".wav", title: "Tom " + f + " Hz", mono, rate: 44100, sec: 3, status: "", pitch: 0 });
      }
      render();
      await generate();
      const a = $("#download");
      if (a.getAttribute("aria-disabled") === "true") throw new Error("download continua desabilitado");
      const rom = new Uint8Array(await (await fetch(a.href)).arrayBuffer());
      let s = 0; for (const v of rom) s = (s + v) & 0xFFFF;
      out.textContent = `SELFTEST_OK size=${rom.length} checksum=${s.toString(16)} header=${((rom[0xFFDE] | rom[0xFFDF] << 8)).toString(16)} tracks=${rom[0xDFF5]} log=${$("#log").textContent}`;
    } catch (e) { out.textContent = "SELFTEST_FALHOU " + e; }
  })();
}
