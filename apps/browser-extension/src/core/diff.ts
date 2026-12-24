import { ToolError } from "./bytes.ts";

export type DiffOptions = { ignoresSpaces?: boolean; ignoresCase?: boolean };
/** Part of a line, marked when it differs from the line beside it. */
export type DiffSpan = { text: string; isChanged: boolean };
export type DiffLine = { number: number; spans: DiffSpan[] };
/** A row in the side-by-side view. A side is missing when that text has no matching line. */
export type DiffRow = { left?: DiffLine; right?: DiffLine; isSame: boolean };
/** A row, or how many unchanged lines are hidden there. */
export type DiffItem = DiffRow | number;
export type Diff = { rows: DiffRow[]; removed: number; added: number };

/** Comparing needs many times the text's size in memory. */
const sizeLimit = 10_000_000;

export function compareText(leftText: string, rightText: string, options: DiffOptions = {}): Diff {
  if (Math.max(leftText.length, rightText.length) > sizeLimit) throw new ToolError("This is too large to compare. The limit is 10 MB on each side.");
  const left = linesOf(leftText);
  const right = linesOf(rightText);
  const key = (line: string) => {
    if (options.ignoresSpaces) line = line.trim().replace(/\s+/g, " ");
    return options.ignoresCase ? line.toLowerCase() : line;
  };
  const rows: DiffRow[] = [];
  let [removed, added, l, r] = [0, 0, 0, 0];
  for (const [nextLeft, nextRight] of [...findMatches(left.map(key), right.map(key)), [left.length, right.length] as const]) {
    removed += nextLeft - l;
    added += nextRight - r;
    while (l < nextLeft || r < nextRight) {
      const row: DiffRow = { isSame: false };
      if (l < nextLeft && r < nextRight) {
        const [oldSpans, newSpans] = compareWords(left[l]!, right[r]!);
        row.left = { number: ++l, spans: oldSpans };
        row.right = { number: ++r, spans: newSpans };
      } else if (l < nextLeft) row.left = { number: l + 1, spans: plain(left[l++]!) };
      else row.right = { number: r + 1, spans: plain(right[r++]!) };
      rows.push(row);
    }
    if (l < left.length && r < right.length) rows.push({ left: { number: l + 1, spans: plain(left[l++]!) }, right: { number: r + 1, spans: plain(right[r++]!) }, isSame: true });
  }
  return { rows, removed, added };
}

/** The rows to show. With `context`, unchanged lines further than that from a change are hidden. */
export function diffItems(rows: DiffRow[], { context, inline = false }: { context?: number | undefined; inline?: boolean } = {}): DiffItem[] {
  const items: DiffItem[] = [];
  const add = (more: DiffItem[]) => {
    for (const item of more) items.push(item); // Spreading a very long list would fail.
  };
  for (let index = 0, end = 0; index < rows.length; index = end) {
    const { isSame } = rows[index]!;
    while (end < rows.length && rows[end]!.isSame === isSame) end++;
    const run = rows.slice(index, end);
    if (isSame) {
      const head = index === 0 ? 0 : (context ?? 0);
      const tail = end === rows.length ? 0 : (context ?? 0);
      if (context !== undefined && run.length > head + tail + 1) {
        add(run.slice(0, head));
        items.push(run.length - head - tail);
        add(run.slice(run.length - tail));
      } else add(run);
    } else if (inline) {
      // Inline shows everything removed, then everything added.
      add(run.flatMap(({ left }) => (left ? [{ left, isSame }] : [])));
      add(run.flatMap(({ right }) => (right ? [{ right, isSame }] : [])));
    } else add(run);
  }
  return items;
}

const linesOf = (text: string): string[] => (text ? text.split(/\r?\n/) : []);
const plain = (text: string): DiffSpan[] => [{ text, isChanged: false }];

function compareWords(old: string, changed: string): [DiffSpan[], DiffSpan[]] {
  const unmarked: [DiffSpan[], DiffSpan[]] = [plain(old), plain(changed)];
  // Checked first, because splitting a line of several MB takes a long time.
  if (old.length > 20_000 || changed.length > 20_000) return unmarked;
  const a = wordsOf(old);
  const b = wordsOf(changed);
  if (a.length > 1000 || b.length > 1000) return unmarked;
  const matches = findMatches(a, b);
  // Marking nearly the whole line is just noise.
  const shared = matches.reduce((sum, [index]) => sum + (a[index]!.trim() ? a[index]!.length : 0), 0);
  if (shared * 10 < Math.max(old.length, changed.length) * 3) return unmarked;
  return [spans(a, new Set(matches.map(([index]) => index))), spans(b, new Set(matches.map(([, index]) => index)))];
}

function spans(words: string[], same: Set<number>): DiffSpan[] {
  const result: DiffSpan[] = [];
  words.forEach((word, index) => {
    const isChanged = !same.has(index);
    const last = result.at(-1);
    if (last?.isChanged === isChanged) last.text += word;
    else result.push({ text: word, isChanged });
  });
  return result;
}

/** Words, runs of spaces, and single punctuation marks. */
const wordsOf = (line: string): string[] => line.match(/[\p{L}\p{M}\p{N}_]+|\s+|[^]/gu) ?? [];

type Match = readonly [left: number, right: number];
/** Above this many comparisons, a section with nothing unique in it counts as all changed. */
const exactLimit = 4_000_000;

/**
 * Finds what two lists share, in order. Lines that appear once in both are matched first, which
 * keeps results readable and large files fast.
 */
function findMatches(a: string[], b: string[]): Match[] {
  const result: Match[] = [];
  const pending = [[0, a.length, 0, b.length] as const];
  for (let section = pending.pop(); section; section = pending.pop()) {
    let [left, leftEnd, right, rightEnd] = section;
    while (left < leftEnd && right < rightEnd && a[left] === b[right]) result.push([left++, right++]);
    while (left < leftEnd && right < rightEnd && a[leftEnd - 1] === b[rightEnd - 1]) result.push([--leftEnd, --rightEnd]);
    if (left === leftEnd || right === rightEnd) continue;
    const anchors = uniqueMatches(a, b, left, leftEnd, right, rightEnd);
    if (!anchors.length) {
      if ((leftEnd - left) * (rightEnd - right) <= exactLimit) result.push(...exactMatches(a, b, left, leftEnd, right, rightEnd));
      continue;
    }
    for (const [x, y] of [...anchors, [leftEnd, rightEnd] as const]) {
      pending.push([left, x, right, y]);
      if (x < leftEnd) result.push([x, y]);
      left = x + 1;
      right = y + 1;
    }
  }
  return result.sort((x, y) => x[0] - y[0]);
}

function uniqueMatches(a: string[], b: string[], left: number, leftEnd: number, right: number, rightEnd: number): Match[] {
  const positions = (list: string[], start: number, end: number) => {
    const found = new Map<string, number>();
    for (let index = start; index < end; index++) found.set(list[index]!, found.has(list[index]!) ? -1 : index);
    return found;
  };
  const inRight = positions(b, right, rightEnd);
  const pairs: Match[] = [];
  for (const [item, x] of positions(a, left, leftEnd)) {
    const y = inRight.get(item) ?? -1;
    if (x >= 0 && y >= 0) pairs.push([x, y]);
  }
  pairs.sort((x, y) => x[0] - y[0]);
  // Keep the longest set of pairs that is in order on both sides.
  const tops: number[] = [];
  const previous: (number | undefined)[] = [];
  pairs.forEach(([, y], index) => {
    let low = 0;
    let high = tops.length;
    while (low < high) {
      const middle = (low + high) >> 1;
      if (pairs[tops[middle]!]![1] < y) low = middle + 1;
      else high = middle;
    }
    previous.push(tops[low - 1]);
    tops[low] = index;
  });
  const result: Match[] = [];
  for (let next = tops.at(-1); next !== undefined; next = previous[next]) result.push(pairs[next]!);
  return result.reverse();
}

/** The longest list of matches, by comparing everything with everything. */
function exactMatches(a: string[], b: string[], left: number, leftEnd: number, right: number, rightEnd: number): Match[] {
  const width = rightEnd - right + 1;
  // The most matches from each pair of positions to the end.
  const lengths = new Uint32Array((leftEnd - left + 1) * width);
  for (let x = leftEnd - 1; x >= left; x--) {
    for (let y = rightEnd - 1; y >= right; y--) {
      const cell = (x - left) * width + y - right;
      lengths[cell] = a[x] === b[y] ? lengths[cell + width + 1]! + 1 : Math.max(lengths[cell + width]!, lengths[cell + 1]!);
    }
  }
  const result: Match[] = [];
  for (let x = left, y = right; x < leftEnd && y < rightEnd; ) {
    const cell = (x - left) * width + y - right;
    if (a[x] === b[y]) result.push([x++, y++]);
    else if (lengths[cell + width]! >= lengths[cell + 1]!) x++;
    else y++;
  }
  return result;
}
