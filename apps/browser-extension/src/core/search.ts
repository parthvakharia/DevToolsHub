import { encode, type Steps } from "./bytes.ts";

const lowercase = (byte: number): number => (byte >= 0x41 && byte <= 0x5a ? byte | 0x20 : byte);

/** Where each match starts. Upper and lower case match for A to Z; other characters must be the same. */
export function* search(bytes: Uint8Array, query: string): Steps<Uint32Array<ArrayBuffer>> {
  const pattern = encode(query).map(lowercase);
  let matches = new Uint32Array(256);
  let count = 0;
  if (!pattern.length) return matches.slice(0, 0);
  const first = pattern[0]!;
  const last = bytes.length - pattern.length;
  let pause = 0;
  for (let index = 0; index <= last; index++) {
    if (index >= pause) {
      yield;
      pause = index + 0x40000;
    }
    if (lowercase(bytes[index]!) !== first) continue;
    let length = 1;
    while (length < pattern.length && lowercase(bytes[index + length]!) === pattern[length]) length++;
    if (length < pattern.length) continue;
    if (count === matches.length) {
      const larger = new Uint32Array(count * 2);
      larger.set(matches);
      matches = larger;
    }
    matches[count++] = index;
    index += pattern.length - 1;
  }
  return matches.slice(0, count);
}
