export const hashAlgorithms = ["MD5", "SHA-1", "SHA-256", "SHA-384", "SHA-512"] as const;
export type HashAlgorithm = (typeof hashAlgorithms)[number];
export type Hashes = Record<HashAlgorithm, string>;

const hexLengths = [32, 40, 64, 96, 128];

/** Every checksum, or every HMAC when there's a key. In lowercase hex. */
export async function hashAll(data: Uint8Array<ArrayBuffer>, key?: Uint8Array<ArrayBuffer>): Promise<Hashes> {
  const results = hashAlgorithms.map(async (algorithm) => {
    if (algorithm === "MD5") return key ? hmacMD5(data, key) : md5(data);
    if (!key) return new Uint8Array(await crypto.subtle.digest(algorithm, data));
    // Web Crypto refuses an empty key. A key is padded with zeros, so one zero is the same key.
    const imported = await crypto.subtle.importKey("raw", key.length ? key : new Uint8Array(1), { name: "HMAC", hash: algorithm }, false, ["sign"]);
    return new Uint8Array(await crypto.subtle.sign("HMAC", imported, data));
  });
  const hex = (await Promise.all(results)).map(toHex);
  return Object.fromEntries(hashAlgorithms.map((algorithm, index) => [algorithm, hex[index]!])) as Hashes;
}

const toHex = (bytes: Uint8Array): string => Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");

// Web Crypto has no MD5. Constants and steps from RFC 1321.
const shifts = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21];
const sines = Int32Array.from({ length: 64 }, (_, index) => Math.floor(Math.abs(Math.sin(index + 1)) * 2 ** 32) | 0);

export function md5(data: Uint8Array): Uint8Array<ArrayBuffer> {
  const state = Int32Array.of(0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476);
  const whole = data.length - (data.length % 64);
  addBlocks(state, new DataView(data.buffer, data.byteOffset, whole));
  const rest = data.subarray(whole);
  const end = new Uint8Array(rest.length < 56 ? 64 : 128);
  end.set(rest);
  end[rest.length] = 0x80;
  const view = new DataView(end.buffer);
  view.setBigUint64(end.length - 8, BigInt(data.length) * 8n, true);
  addBlocks(state, view);
  const result = new DataView(new ArrayBuffer(16));
  state.forEach((word, index) => result.setInt32(index * 4, word, true));
  return new Uint8Array(result.buffer);
}

function addBlocks(state: Int32Array, view: DataView): void {
  const words = new Int32Array(16);
  for (let start = 0; start < view.byteLength; start += 64) {
    for (let index = 0; index < 16; index++) words[index] = view.getInt32(start + index * 4, true);
    let a = state[0]!;
    let b = state[1]!;
    let c = state[2]!;
    let d = state[3]!;
    for (let step = 0; step < 64; step++) {
      const round = step >> 4;
      const mixed = round === 0 ? (b & c) | (~b & d) : round === 1 ? (d & b) | (~d & c) : round === 2 ? b ^ c ^ d : c ^ (b | ~d);
      const word = round === 0 ? step : round === 1 ? (5 * step + 1) & 15 : round === 2 ? (3 * step + 5) & 15 : (7 * step) & 15;
      const sum = (a + mixed + sines[step]! + words[word]!) | 0;
      const shift = shifts[round * 4 + (step & 3)]!;
      a = d;
      d = c;
      c = b;
      b = (b + ((sum << shift) | (sum >>> (32 - shift)))) | 0;
    }
    state[0]! += a;
    state[1]! += b;
    state[2]! += c;
    state[3]! += d;
  }
}

function hmacMD5(data: Uint8Array, key: Uint8Array): Uint8Array<ArrayBuffer> {
  const block = new Uint8Array(64);
  block.set(key.length > 64 ? md5(key) : key);
  const add = (mask: number, bytes: Uint8Array) => {
    const joined = new Uint8Array(64 + bytes.length);
    joined.set(block.map((byte) => byte ^ mask));
    joined.set(bytes, 64);
    return md5(joined);
  };
  return add(0x5c, add(0x36, data));
}

/**
 * Finds a checksum in pasted text, such as the contents of a .sha256 file ("hash  name").
 * Returns it in lowercase, or undefined if there isn't one of a known length.
 */
export function expectedChecksum(text: string): string | undefined {
  return text.toLowerCase().split(/[\s=()*]+/).find((word) => hexLengths.includes(word.length) && /^[0-9a-f]+$/.test(word));
}

/**
 * The line for one file in a list of checksums. Understands "hash  name", "hash *name" and
 * "SHA256 (name) = hash". The name must match exactly, so app.dmg doesn't pick myapp.dmg.
 */
export function checksumLine(fileName: string, text: string): string | undefined {
  return text.split(/\r?\n/).find((line) => {
    const name = (line.match(/\((.*)\) =/) ?? line.match(/^\s*\S+\s+\*?(.*?)\s*$/))?.[1];
    // Lists often include a folder, such as ./dist/app.dmg.
    return name !== undefined && (name === fileName || name.endsWith(`/${fileName}`));
  });
}

export const matchingAlgorithm = (expected: string, results: Hashes): HashAlgorithm | undefined =>
  hashAlgorithms.find((algorithm) => results[algorithm] === expected.toLowerCase());
