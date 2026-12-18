// Parser minimo de ID3v2 (v2.2, 2.3, 2.4): TIT2/TPE1/TALB (e TT2/TP1/TAL). Latin-1, UTF-16 (com/sem BOM) e UTF-8.
function decodeText(b) {
  if (!b.length) return "";
  const enc = b[0], body = b.subarray(1);
  let s;
  if (enc === 0) s = Array.from(body, (c) => String.fromCharCode(c)).join("");
  else if (enc === 3) s = new TextDecoder("utf-8").decode(body);
  else if (enc === 1 || enc === 2) {
    let le = enc === 1 ? true : false, off = 0;
    if (enc === 1 && body.length >= 2) {
      if (body[0] === 0xFF && body[1] === 0xFE) { le = true; off = 2; } else if (body[0] === 0xFE && body[1] === 0xFF) { le = false; off = 2; }
    }
    s = new TextDecoder(le ? "utf-16le" : "utf-16be").decode(body.subarray(off));
  } else s = "";
  return s.split("\0")[0].trim();
}

const syncsafe = (b, o) => (b[o] << 21) | (b[o + 1] << 14) | (b[o + 2] << 7) | b[o + 3];
const be32 = (b, o) => ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) >>> 0;

/** bytes: Uint8Array do arquivo (basta o inicio). Retorna {title, artist, album} (strings vazias se nao houver). */
export function parseId3(bytes) {
  const r = { title: "", artist: "", album: "" };
  if (bytes.length < 10 || bytes[0] !== 0x49 || bytes[1] !== 0x44 || bytes[2] !== 0x33) return r;
  const ver = bytes[3], flags = bytes[5], size = syncsafe(bytes, 6);
  const end = Math.min(bytes.length, 10 + size);
  let o = 10;
  if (flags & 0x40 && ver >= 3) o += ver === 4 ? syncsafe(bytes, o) : 4 + be32(bytes, o);   // cabecalho estendido
  const names = ver === 2 ? { TT2: "title", TP1: "artist", TAL: "album" } : { TIT2: "title", TPE1: "artist", TALB: "album" };
  const hdr = ver === 2 ? 6 : 10;
  while (o + hdr <= end) {
    const id = String.fromCharCode(...bytes.subarray(o, o + (ver === 2 ? 3 : 4)));
    if (!/^[A-Z0-9]{3,4}$/.test(id)) break;                                            // acabou: preenchimento
    const n = ver === 2 ? (bytes[o + 3] << 16) | (bytes[o + 4] << 8) | bytes[o + 5] : ver === 4 ? syncsafe(bytes, o + 4) : be32(bytes, o + 4);
    const body = bytes.subarray(o + hdr, Math.min(end, o + hdr + n));
    if (names[id] && !r[names[id]]) r[names[id]] = decodeText(body);
    o += hdr + n;
  }
  return r;
}

/** Nome para exibir: "Artista - Titulo", ou o nome do arquivo sem extensao. */
export function displayTitle(tags, fileName) {
  const base = fileName.replace(/\.[^.]+$/, "");
  if (tags.title) return tags.artist ? `${tags.artist} - ${tags.title}` : tags.title;
  return base;
}
