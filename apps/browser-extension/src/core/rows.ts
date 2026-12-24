import { isContinuation, type Steps } from "./bytes.ts";

/** Where each row on screen starts, when long lines wrap after some number of characters. */
export function* findRows(bytes: Uint8Array, columns: number): Steps<Uint32Array<ArrayBuffer>> {
  let starts = new Uint32Array(Math.max(1024, bytes.length >> 5));
  let count = 1;
  let width = 0;
  for (let index = 0; index < bytes.length; index++) {
    if ((index & 0x3ffff) === 0) yield;
    const byte = bytes[index]!;
    let start = -1;
    if (byte === 0x0a) {
      start = index + 1;
      width = 0;
    } else if (!isContinuation(byte) && ++width > columns) {
      start = index;
      width = 1;
    }
    if (start < 0) continue;
    if (count === starts.length) {
      const larger = new Uint32Array(count * 2);
      larger.set(starts);
      starts = larger;
    }
    starts[count++] = start;
  }
  return starts.slice(0, count);
}

/** The last entry at or before a position. Entries must be in order. */
export function lastAtOrBefore(starts: Uint32Array, position: number): number {
  let low = 0;
  let high = starts.length;
  while (low < high) {
    const middle = (low + high) >>> 1;
    if (starts[middle]! <= position) low = middle + 1;
    else high = middle;
  }
  return low - 1;
}
