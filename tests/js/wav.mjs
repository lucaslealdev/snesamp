// leitor minimo de WAV PCM 16 bits mono para os testes
import { readFileSync } from "node:fs";
export function readWav(path) {
  const b = readFileSync(path);
  let o = 12, fs = 0, data = null;
  while (o + 8 <= b.length) {
    const id = b.toString("ascii", o, o + 4), n = b.readUInt32LE(o + 4);
    if (id === "fmt ") fs = b.readUInt32LE(o + 12);
    if (id === "data") data = b.subarray(o + 8, o + 8 + n);
    o += 8 + n + (n & 1);
  }
  const x = new Float64Array(data.length / 2);
  for (let i = 0; i < x.length; i++) x[i] = data.readInt16LE(i * 2);
  return { x, fs };
}
