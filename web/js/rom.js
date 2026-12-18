// Montagem da ROM: alocador, tabela de faixas, titulos, checksum. Referencia: tools/inject_table.py (os bytes devem ser identicos;
// tests/js/rom.test.mjs compara). Tudo vem do manifesto do template (manifest.json), nenhum endereco fixo aqui.
export const BLK = 9;
export const DEFAULT_SEED = 0xACE1;     // semente do embaralhamento (LCG do player), guardada no bloco de informacoes (+8)

export const cpuAddr = (m, off) => m.cpuBase + off;           // HiROM 4 MB; ExHiROM entra na etapa 7
/** Fim da area utilizavel para dados (arquivo). */
export const usableEnd = (m) => m.romSize;

export function titleBytes(t, size = 32) {
  const b = new Uint8Array(size);
  let n = 0;
  for (const ch of t) {
    if (n >= size - 1) break;
    const c = ch.codePointAt(0);
    b[n++] = c >= 32 && c < 127 ? c : 63;                      // fora da fonte -> '?'
  }
  return b;
}

/** tracks: [{brr: Uint8Array, spectrum?: Uint8Array}] -> [{start, nBlocks, specStart, specFrames, end}] */
export function allocate(m, tracks) {
  const bank = m.bankSize;
  let cur = m.dataStart;
  return tracks.map(({ brr, spectrum }) => {
    const spec = spectrum || new Uint8Array(0);
    if (brr.length % BLK || spec.length % 8) throw new Error("tamanho de BRR/espectro invalido");
    let lo = cur % bank;
    if (lo % BLK) lo += BLK - (lo % BLK);
    cur = lo > bank - BLK ? cur + bank - (cur % bank) : cur - (cur % bank) + lo;
    const start = cur;
    let pos = cur;
    for (let i = 0; i < brr.length / BLK; i++) {
      if (pos % bank > bank - BLK) pos += bank - (pos % bank);
      pos += BLK;
    }
    let specStart = 0;
    if (spec.length) { specStart = Math.ceil(pos / 8) * 8; pos = specStart + spec.length; }
    cur = pos;
    return { start, nBlocks: brr.length / BLK, specStart, specFrames: spec.length / 8, end: pos };
  });
}

/**
 * Soma de todos os bytes mod 65536 (ROM em potencia de 2); escreve complemento e checksum no cabecalho.
 * Retorna {checksum, complement}. Mesma conta de tools/fix_checksum.py.
 */
export function fixChecksum(rom, h) {
  rom.set([0xFF, 0xFF, 0x00, 0x00], h + 0x1C);
  let s = 0;
  for (let i = 0; i < rom.length; i++) s = (s + rom[i]) & 0xFFFF;
  const c = s ^ 0xFFFF;
  rom.set([c & 255, c >> 8, s & 255, s >> 8], h + 0x1C);
  return { checksum: s, complement: c };
}

/**
 * tpl: {bytes: Uint8Array, manifest}. tracks: [{title, brr, spectrum?, pitch, durationS, keyEvery?, flags?}].
 * Devolve a ROM (Uint8Array, mesmo tamanho do template).
 */
export function buildRom(tpl, tracks, seed = DEFAULT_SEED) {
  const m = tpl.manifest;
  if (tracks.length > m.maxTracks) throw new Error(`no maximo ${m.maxTracks} faixas`);
  const rom = new Uint8Array(tpl.bytes);
  const plan = allocate(m, tracks);
  const dv = new DataView(rom.buffer);
  tracks.forEach((t, i) => {
    const p = plan[i];
    if (p.end > usableEnd(m)) throw new Error("ROM cheia");
    let pos = p.start;
    for (let b = 0; b < p.nBlocks; b++) {
      if (pos % m.bankSize > m.bankSize - BLK) pos += m.bankSize - (pos % m.bankSize);
      rom.set(t.brr.subarray(b * BLK, (b + 1) * BLK), pos);
      pos += BLK;
    }
    if (t.spectrum && t.spectrum.length) rom.set(t.spectrum, p.specStart);
    if (!(t.durationS >= 0 && t.durationS <= 5999)) throw new Error("duracao fora de 0..5999 s");
    const o = m.trackTable + i * m.recordSize;
    const put24 = (at, v) => { rom[at] = v & 255; rom[at + 1] = (v >> 8) & 255; rom[at + 2] = (v >> 16) & 255; };
    put24(o, cpuAddr(m, p.start));
    put24(o + 3, p.nBlocks);
    dv.setUint16(o + 6, t.pitch, true);
    put24(o + 8, p.specStart ? cpuAddr(m, p.specStart) : 0);
    dv.setUint16(o + 11, p.specFrames, true);
    put24(o + 13, 0xFFFFFF);
    dv.setUint16(o + 16, t.keyEvery || 0, true);
    dv.setUint16(o + 18, t.durationS, true);
    dv.setUint16(o + 20, i, true);
    rom[o + 22] = t.flags || 0;
    rom[o + 23] = 0;
    rom.set(titleBytes(t.title, m.titleSize), m.titleTable + i * m.titleSize);
  });
  rom[m.infoBlock + 5] = tracks.length;
  dv.setUint16(m.infoBlock + 8, seed, true);
  fixChecksum(rom, m.headerOffset);
  return rom;
}

/** Le a tabela de volta (testes): [{addr,nBlocks,pitch,durationS,title,brr,specFrames,spectrum}] */
export function readTracks(rom, m) {
  const dv = new DataView(rom.buffer, rom.byteOffset, rom.byteLength);
  const magic = String.fromCharCode(...rom.subarray(m.infoBlock, m.infoBlock + 4));
  if (magic !== "SAMP") throw new Error("magica SAMP ausente");
  const get24 = (at) => rom[at] | (rom[at + 1] << 8) | (rom[at + 2] << 16);
  const out = [];
  for (let i = 0; i < rom[m.infoBlock + 5]; i++) {
    const o = m.trackTable + i * m.recordSize;
    const addr = get24(o), n = get24(o + 3), saddr = get24(o + 8), sframes = dv.getUint16(o + 11, true);
    const tidx = dv.getUint16(o + 20, true), t = m.titleTable + tidx * m.titleSize;
    let e = t; while (rom[e]) e++;
    const brr = new Uint8Array(n * BLK);
    let pos = addr - m.cpuBase;
    for (let b = 0; b < n; b++) {
      brr.set(rom.subarray(pos, pos + BLK), b * BLK);
      pos += BLK;
      if (pos % m.bankSize >= m.bankSize - BLK + 1) pos += m.bankSize - (pos % m.bankSize);
    }
    out.push({ addr, nBlocks: n, pitch: dv.getUint16(o + 6, true), durationS: dv.getUint16(o + 18, true),
      title: String.fromCharCode(...rom.subarray(t, e)), brr, specFrames: sframes,
      spectrum: saddr ? rom.slice(saddr - m.cpuBase, saddr - m.cpuBase + 8 * sframes) : new Uint8Array(0) });
  }
  return out;
}
