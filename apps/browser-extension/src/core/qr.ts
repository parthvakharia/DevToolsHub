export type Correction = "L" | "M" | "Q" | "H";

/** The most a QR code holds, in bytes, at the lowest correction level. */
export const qrLimit = 2953;

// From ISO/IEC 18004, for versions 1 to 40.
const checkSizes: Record<Correction, number[]> = {
  L: [7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
  M: [10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28],
  Q: [13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
  H: [17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
};
const blockCounts: Record<Correction, number[]> = {
  L: [1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25],
  M: [1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49],
  Q: [1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68],
  H: [1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81],
};
const levelBits: Record<Correction, number> = { L: 1, M: 0, Q: 3, H: 2 };

/** The squares of a QR code, true for dark, without the empty border. Undefined if the text is too long. */
export function makeQR(text: string, correction: Correction = "M"): boolean[][] | undefined {
  const data = new TextEncoder().encode(text);
  for (let version = 1; version <= 40; version++) {
    const lengthBits = version < 10 ? 8 : 16;
    const capacity = dataSize(version, correction);
    if (4 + lengthBits + data.length * 8 <= capacity * 8) return draw(version, correction, addChecks(version, correction, pack(data, lengthBits, capacity)));
  }
  return undefined;
}

/** How many bytes fit in all the squares that aren't part of a fixed pattern. */
function rawSize(version: number): number {
  let squares = (16 * version + 128) * version + 64;
  if (version >= 2) {
    const markers = Math.floor(version / 7) + 2;
    squares -= (25 * markers - 10) * markers - 55;
    if (version >= 7) squares -= 36;
  }
  return squares >> 3;
}

const dataSize = (version: number, correction: Correction): number => rawSize(version) - checkSizes[correction][version - 1]! * blockCounts[correction][version - 1]!;

function pack(data: Uint8Array, lengthBits: number, capacity: number): Uint8Array {
  const result = new Uint8Array(capacity);
  let position = 0;
  const add = (value: number, count: number) => {
    for (let bit = count - 1; bit >= 0; bit--, position++) result[position >> 3]! |= ((value >> bit) & 1) << (7 - (position & 7));
  };
  add(4, 4); // Bytes, rather than only digits or capitals.
  add(data.length, lengthBits);
  for (const byte of data) add(byte, 8);
  // Then up to four zeros, zeros to the next whole byte, and filler.
  const end = Math.ceil(Math.min(position + 4, capacity * 8) / 8);
  for (let index = end; index < capacity; index++) result[index] = (index - end) % 2 ? 0x11 : 0xec;
  return result;
}

/** Multiplies in the field that the error correction uses. */
function multiply(a: number, b: number): number {
  let result = 0;
  for (let bit = 7; bit >= 0; bit--) result = (result << 1) ^ ((result >> 7) * 0x11d) ^ (((b >> bit) & 1) * a);
  return result;
}

/** Splits the data into blocks, adds error correction to each, and mixes them together. */
function addChecks(version: number, correction: Correction, data: Uint8Array): Uint8Array {
  const count = blockCounts[correction][version - 1]!;
  const checkSize = checkSizes[correction][version - 1]!;
  const total = rawSize(version);
  const shortSize = Math.floor(total / count) - checkSize;
  const shortCount = count - (total % count);

  const divisor = new Uint8Array(checkSize);
  divisor[checkSize - 1] = 1;
  for (let step = 0, root = 1; step < checkSize; step++, root = multiply(root, 2)) {
    for (let index = 0; index < checkSize; index++) divisor[index] = multiply(divisor[index]!, root) ^ (divisor[index + 1] ?? 0);
  }
  const blocks: Uint8Array[] = [];
  const checks: Uint8Array[] = [];
  for (let block = 0, start = 0; block < count; block++) {
    const bytes = data.subarray(start, (start += shortSize + (block < shortCount ? 0 : 1)));
    const check = new Uint8Array(checkSize);
    for (const byte of bytes) {
      const factor = byte ^ check[0]!;
      check.copyWithin(0, 1);
      check[checkSize - 1] = 0;
      divisor.forEach((value, index) => (check[index]! ^= multiply(value, factor)));
    }
    blocks.push(bytes);
    checks.push(check);
  }
  const result: number[] = [];
  for (let index = 0; index <= shortSize; index++) for (const block of blocks) if (index < block.length) result.push(block[index]!);
  for (let index = 0; index < checkSize; index++) for (const check of checks) result.push(check[index]!);
  return Uint8Array.from(result);
}

/** Rules that flip some of the squares, so there are no large plain areas. */
const masks: ((x: number, y: number) => boolean)[] = [
  (x, y) => (x + y) % 2 === 0,
  (_, y) => y % 2 === 0,
  (x) => x % 3 === 0,
  (x, y) => (x + y) % 3 === 0,
  (x, y) => (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0,
  (x, y) => ((x * y) % 2) + ((x * y) % 3) === 0,
  (x, y) => (((x * y) % 2) + ((x * y) % 3)) % 2 === 0,
  (x, y) => (((x + y) % 2) + ((x * y) % 3)) % 2 === 0,
];

function draw(version: number, correction: Correction, bytes: Uint8Array): boolean[][] {
  const size = version * 4 + 17;
  const squares = Array.from({ length: size }, () => new Array<boolean>(size).fill(false));
  const fixed = squares.map((row) => [...row]);
  const set = (x: number, y: number, isDark: boolean) => {
    if (x < 0 || y < 0 || x >= size || y >= size) return;
    squares[y]![x] = isDark;
    fixed[y]![x] = true;
  };
  const isSet = (value: number, bit: number) => ((value >> bit) & 1) === 1;

  for (let index = 0; index < size; index++) {
    set(6, index, index % 2 === 0);
    set(index, 6, index % 2 === 0);
  }
  for (const [centerX, centerY] of [[3, 3], [size - 4, 3], [3, size - 4]] as const) {
    for (let y = -4; y <= 4; y++) {
      for (let x = -4; x <= 4; x++) {
        const distance = Math.max(Math.abs(x), Math.abs(y));
        set(centerX + x, centerY + y, distance !== 2 && distance !== 4);
      }
    }
  }
  const markers = markerPositions(version);
  const last = markers.length - 1;
  markers.forEach((centerX, column) =>
    markers.forEach((centerY, row) => {
      if ((column === 0 && row === 0) || (column === 0 && row === last) || (column === last && row === 0)) return;
      for (let y = -2; y <= 2; y++) for (let x = -2; x <= 2; x++) set(centerX + x, centerY + y, Math.max(Math.abs(x), Math.abs(y)) !== 1);
    }),
  );
  if (version >= 7) {
    let check = version;
    for (let step = 0; step < 12; step++) check = (check << 1) ^ ((check >> 11) * 0x1f25);
    const bits = (version << 12) | check;
    for (let bit = 0; bit < 18; bit++) {
      const [a, b] = [size - 11 + (bit % 3), Math.floor(bit / 3)];
      set(a, b, isSet(bits, bit));
      set(b, a, isSet(bits, bit));
    }
  }
  const drawFormat = (mask: number) => {
    const value = (levelBits[correction] << 3) | mask;
    let check = value;
    for (let step = 0; step < 10; step++) check = (check << 1) ^ ((check >> 9) * 0x537);
    const bits = ((value << 10) | check) ^ 0x5412;
    for (let bit = 0; bit < 15; bit++) {
      // Down and around the top left corner, skipping the dotted lines.
      if (bit < 8) set(8, bit < 6 ? bit : bit + 1, isSet(bits, bit));
      else set(bit === 8 ? 7 : 14 - bit, 8, isSet(bits, bit));
      // Split between the other two corners.
      if (bit < 8) set(size - 1 - bit, 8, isSet(bits, bit));
      else set(8, size - 15 + bit, isSet(bits, bit));
    }
    set(8, size - 8, true);
  };
  drawFormat(0);

  // In columns two wide, going up and down from the bottom right.
  let position = 0;
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    for (let step = 0; step < size; step++) {
      const y = ((right + 1) & 2) === 0 ? size - 1 - step : step;
      for (const x of [right, right - 1]) {
        if (fixed[y]![x] || position >= bytes.length * 8) continue;
        squares[y]![x] = isSet(bytes[position >> 3]!, 7 - (position & 7));
        position++;
      }
    }
  }

  const flip = (mask: number) => {
    for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) if (!fixed[y]![x] && masks[mask]!(x, y)) squares[y]![x] = !squares[y]![x];
  };
  let best = 0;
  let lowest = Infinity;
  for (let mask = 0; mask < 8; mask++) {
    flip(mask);
    drawFormat(mask);
    const score = penalty(squares);
    if (score < lowest) [best, lowest] = [mask, score];
    flip(mask);
  }
  flip(best);
  drawFormat(best);
  return squares;
}

function markerPositions(version: number): number[] {
  if (version === 1) return [];
  const count = Math.floor(version / 7) + 2;
  const gap = version === 32 ? 26 : Math.ceil((version * 4 + 4) / (count * 2 - 2)) * 2;
  return [6, ...Array.from({ length: count - 1 }, (_, index) => version * 4 + 10 - index * gap).reverse()];
}

/** How hard a code is to scan. */
function penalty(squares: boolean[][]): number {
  const size = squares.length;
  const rows = squares.map((row) => row.map(Number).join(""));
  const columns = squares.map((_, x) => squares.map((row) => Number(row[x])).join(""));
  let score = 0;
  for (const line of [...rows, ...columns]) {
    for (const [run] of line.matchAll(/0{5,}|1{5,}/g)) score += run.length - 2;
    // Looks like a corner marker.
    score += 40 * (line.match(/(?=10111010000|00001011101)/g)?.length ?? 0);
  }
  let dark = 0;
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const value = squares[y]![x];
      if (value) dark++;
      if (x && y && value === squares[y]![x - 1] && value === squares[y - 1]![x] && value === squares[y - 1]![x - 1]) score += 3;
    }
  }
  return score + 10 * Math.floor(Math.abs((dark * 20) / (size * size) - 10));
}
