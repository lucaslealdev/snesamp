// Montagem da ROM: alocador, tabela de faixas, titulos, checksum. Referencia: tools/inject_table.py (os bytes devem ser identicos;
// tests/js/rom.test.mjs compara). Tudo vem do manifesto do template (manifest.json), nenhum endereco fixo aqui.
export const BLK = 9;
export const DEFAULT_SEED = 0xACE1;     // semente do embaralhamento (LCG do player), guardada no bloco de informacoes (+8)

/** Deslocamento no arquivo -> endereco da CPU. HiROM: $C00000 + off. ExHiROM: a 2a metade (arquivo $400000+) fica nos bancos
 *  $40-$7D, ou seja, endereco = deslocamento. */
export const cpuAddr = (m, off) => (off >= 0x400000 ? off : m.cpuBase + off);
/** Endereco da CPU -> deslocamento no arquivo (inverso de cpuAddr). */
export const fileOff = (m, a) => (a >= m.cpuBase ? a - m.cpuBase : a);
/** Fim da ultima regiao de dados (arquivo). */
export const usableEnd = (m) => regionsOf(m).at(-1)[1];
export const regionsOf = (m) => m.regions || [[m.dataStart, m.romSize]];
/** Bytes disponiveis para audio e espectro. */
export const dataBytes = (m) => regionsOf(m).reduce((a, [s, e]) => a + e - s, 0);
/** Se pos esta fora das regioes de dados, vai para o inicio da proxima (Infinity se acabou). */
function intoRegion(m, pos) {
  for (const [s, e] of regionsOf(m)) { if (pos < s) return s; if (pos < e) return pos; }
  return Infinity;
}
/** Posicao valida para um bloco BRR: nao cruza o fim do banco (o leitor pula quando lo >= bankSize - 8) e esta numa regiao. */
function blockPos(m, pos) {
  for (;;) {
    if (pos % m.bankSize > m.bankSize - BLK) pos += m.bankSize - (pos % m.bankSize);
    const q = intoRegion(m, pos);
    if (q === pos) return pos;
    pos = q;
    if (pos === Infinity) return pos;
  }
}
/** Proximo bloco depois de um bloco em pos (mesma regra do 65816: banco novo quando lo >= bankSize - 8; $FF -> $41). */
function nextBlock(m, pos) { return blockPos(m, pos + BLK); }

export function titleBytes(t, size = 32) {
  const b = new Uint8Array(size);
  let n = 0;
  for (const ch of t) {
    if (n >= size - 1) break;
    const c = ch.codePointAt(0);
    b[n++] = (c >= 32 && c < 127) || (c >= 160 && c <= 255) ? c : 63;   // ASCII e Latin-1 (a fonte da ROM tem os dois); resto -> '?'
  }
  return b;
}

/** tracks: [{brr: Uint8Array, spectrum?: Uint8Array}] -> [{start, nBlocks, specStart, specFrames, end}]
 *  Regras (iguais em tools/inject_table.py): a faixa comeca em multiplo de 9 dentro do banco; nenhum bloco cruza banco nem sai
 *  das regioes de dados; o espectro (8 B por quadro, alinhado a 8) vem logo depois e nao cruza o fim de uma regiao (o 65816 le
 *  o espectro com aritmetica linear de 24 bits, que nao pula de $FF para $41). end = Infinity se nao coube. */
export function allocate(m, tracks) {
  const bank = m.bankSize;
  let cur = m.dataStart;
  return tracks.map(({ brr, spectrum }) => {
    const spec = spectrum || new Uint8Array(0);
    if (brr.length % BLK || spec.length % 8) throw new Error("tamanho de BRR/espectro invalido");
    let lo = cur % bank;
    if (lo % BLK) cur += BLK - (lo % BLK);
    const start = blockPos(m, cur);
    let pos = start, last = start;
    const n = brr.length / BLK;
    for (let i = 0; i < n; i++) { last = pos; pos = nextBlock(m, pos); }
    let end = n ? last + BLK : start;
    let specStart = 0;
    if (spec.length) {
      specStart = intoRegion(m, Math.ceil(end / 8) * 8);
      const reg = regionsOf(m).find(([s, e]) => specStart >= s && specStart < e);
      if (reg && specStart + spec.length > reg[1]) specStart = intoRegion(m, reg[1]);
      end = specStart + spec.length;
    }
    if (!Number.isFinite(end) || !Number.isFinite(start)) end = Infinity;
    cur = end;
    return { start, nBlocks: n, specStart, specFrames: spec.length / 8, end };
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
/** opts.font: bytes de uma fonte alternativa (mesmo formato de font.bin) gravada em manifest.fontOffset. */
export function buildRom(tpl, tracks, seed = DEFAULT_SEED, opts = {}) {
  const m = tpl.manifest;
  if (tracks.length > m.maxTracks) throw new Error(`no maximo ${m.maxTracks} faixas`);
  const rom = new Uint8Array(tpl.bytes);
  const plan = allocate(m, tracks);
  const dv = new DataView(rom.buffer);
  tracks.forEach((t, i) => {
    const p = plan[i];
    if (!(p.end <= usableEnd(m))) throw new Error("ROM cheia");
    let pos = p.start;
    for (let b = 0; b < p.nBlocks; b++) {
      rom.set(t.brr.subarray(b * BLK, (b + 1) * BLK), pos);
      pos = nextBlock(m, pos);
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
  if (opts.font) {
    if (opts.font.length !== m.fontSize) throw new Error("fonte com tamanho errado");
    rom.set(opts.font, m.fontOffset);
  }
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
    // le como o 65816: depois de cada bloco, banco novo quando lo >= bankSize - 8; o banco depois de $FF e o $41
    let a = addr;
    for (let b = 0; b < n; b++) {
      const off = fileOff(m, a);
      brr.set(rom.subarray(off, off + BLK), b * BLK);
      a += BLK;
      if ((a & 0xFFFF) >= m.bankSize - BLK + 1) { a = (a & 0xFF0000) + 0x10000; if (a === 0x1000000) a = 0x410000; }
    }
    out.push({ addr, nBlocks: n, pitch: dv.getUint16(o + 6, true), durationS: dv.getUint16(o + 18, true),
      title: new TextDecoder("latin1").decode(rom.subarray(t, e)), brr, specFrames: sframes,
      spectrum: saddr ? rom.slice(fileOff(m, saddr), fileOff(m, saddr) + 8 * sframes) : new Uint8Array(0) });
  }
  return out;
}
