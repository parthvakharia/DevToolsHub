import { code, decode, isContinuation, isSpace, textStart, type Steps } from "./bytes.ts";
import { endOfString } from "./json.ts";
import { lastAtOrBefore } from "./rows.ts";

/** Where an item is: its number within each parent, from the top. The whole document is []. */
export type Path = number[];
export type Kind = "object" | "array" | "string" | "number" | "boolean" | "null";
export type Row = {
  path: Path;
  /** As written, with its quotes. Empty for array items and the whole document. */
  key: string;
  /** Where the value starts. */
  value: number;
  kind: Kind;
  /** Undefined while closed. */
  childCount: number | undefined;
};

/** An open item. Nothing is stored for closed ones, which keeps very large documents small. */
class Branch {
  readonly starts: Uint32Array;
  readonly isObject: boolean;
  readonly open = new Map<number, Branch>();
  constructor(starts: Uint32Array, isObject: boolean) {
    this.starts = starts;
    this.isObject = isObject;
  }
  get rowCount(): number {
    let count = this.starts.length;
    for (const branch of this.open.values()) count += branch.rowCount;
    return count;
  }
  inOrder(): [number, Branch][] {
    return [...this.open].sort(([first], [second]) => first - second);
  }
}

/** The rows of a JSON tree. Only for JSON that's already checked. */
export class JSONTree {
  readonly bytes: Uint8Array;
  readonly #rootStart: number;
  #root: Branch | undefined;

  constructor(bytes: Uint8Array) {
    this.bytes = bytes;
    this.#rootStart = this.#skipSpace(textStart(bytes));
  }

  get rowCount(): number {
    return 1 + (this.#root?.rowCount ?? 0);
  }

  row(index: number): Row {
    if (index === 0) return this.#makeRow([], "", this.#rootStart, this.#root);
    const path: Path = [];
    let branch = this.#root!;
    let rest = index - 1; // Counted from the branch's first row.
    search: for (;;) {
      let inserted = 0; // Rows that open items before this one add.
      for (const [number, open] of branch.inOrder()) {
        const position = number + inserted;
        if (rest <= position) break;
        const count = open.rowCount;
        if (rest <= position + count) {
          path.push(number);
          branch = open;
          rest -= position + 1;
          continue search;
        }
        inserted += count;
      }
      const child = rest - inserted;
      path.push(child);
      const { key, value } = this.#child(branch, child);
      return this.#makeRow(path, key, value, branch.open.get(child));
    }
  }

  /** The row of an item, if its parents are open. */
  indexOf(path: Path): number | undefined {
    let index = 0;
    let branch = this.#root;
    for (const child of path) {
      if (!branch || child >= branch.starts.length) return undefined;
      index += 1 + child;
      for (const [number, open] of branch.open) if (number < child) index += open.rowCount;
      branch = branch.open.get(child);
    }
    return index;
  }

  *open(path: Path): Steps<void> {
    const parent = path.length ? this.#branch(path.slice(0, -1)) : undefined;
    const child = path.at(-1);
    const value = child === undefined ? this.#rootStart : parent ? this.#child(parent, child).value : -1;
    if (value < 0 || !this.#canOpen(value) || this.#branch(path)) return;
    const branch = new Branch(yield* this.#scan(value), this.bytes[value] === code("{"));
    if (child === undefined) this.#root = branch;
    else parent!.open.set(child, branch);
  }

  close(path: Path): void {
    if (path.length) this.#branch(path.slice(0, -1))?.open.delete(path.at(-1)!);
    else this.#root = undefined;
  }

  /** Opens whatever is needed to show the item at a position in the text. */
  *reveal(position: number): Steps<Path> {
    const path: Path = [];
    for (let value = this.#rootStart; this.#canOpen(value) && position > value; ) {
      yield* this.open(path);
      const branch = this.#branch(path)!;
      const child = lastAtOrBefore(branch.starts, position);
      if (child < 0) break;
      const start = this.#child(branch, child).value;
      if (position >= this.#endOfValue(start)) break; // It's the comma or bracket after the item.
      path.push(child);
      value = start;
    }
    return path;
  }

  /** The item's value as written. */
  valueText(row: Row): string {
    return decode(this.bytes, row.value, this.#endOfValue(row.value));
  }

  /** The start of the value, short enough for one row. */
  preview(row: Row): string {
    const limit = Math.min(row.value + 600, this.bytes.length);
    let end = row.value;
    if (row.kind === "string") {
      end++;
      while (end < limit && this.bytes[end] !== code('"')) end += this.bytes[end] === code("\\") ? 2 : 1;
      end++;
    } else while (end < limit && !isSpace(this.bytes[end]!) && !",]}".includes(String.fromCharCode(this.bytes[end]!))) end++;
    if (end < limit) return decode(this.bytes, row.value, end);
    end = limit;
    while (end > row.value && end < this.bytes.length && isContinuation(this.bytes[end]!)) end--;
    return decode(this.bytes, row.value, end) + (end < this.bytes.length ? "…" : "");
  }

  /** The item's path as code, such as $.users[0]["first name"]. */
  pathText(path: Path): string {
    let text = "$";
    let branch = this.#root;
    for (const child of path) {
      if (!branch) break;
      if (branch.isObject) {
        const { key } = this.#child(branch, child);
        const name = key.slice(1, -1);
        text += /^[A-Za-z_$][\w$]*$/.test(name) ? `.${name}` : `[${key}]`;
      } else text += `[${child}]`;
      branch = branch.open.get(child);
    }
    return text;
  }

  #makeRow(path: Path, key: string, value: number, branch: Branch | undefined): Row {
    const first = String.fromCharCode(this.bytes[value]!);
    const kinds: Record<string, Kind> = { "{": "object", "[": "array", '"': "string", t: "boolean", f: "boolean", n: "null" };
    return { path, key, value, kind: kinds[first] ?? "number", childCount: branch?.starts.length };
  }

  #branch(path: Path): Branch | undefined {
    let branch = this.#root;
    for (const child of path) branch = branch?.open.get(child);
    return branch;
  }

  #child(branch: Branch, number: number): { key: string; value: number } {
    const start = branch.starts[number]!;
    if (!branch.isObject) return { key: "", value: start };
    const keyEnd = endOfString(this.bytes, start);
    return { key: decode(this.bytes, start, keyEnd), value: this.#skipSpace(this.#skipSpace(keyEnd) + 1) };
  }

  #canOpen(value: number): boolean {
    return this.bytes[value] === code("{") || this.bytes[value] === code("[");
  }

  #skipSpace(index: number): number {
    while (index < this.bytes.length && isSpace(this.bytes[index]!)) index++;
    return index;
  }

  #endOfValue(start: number): number {
    const { bytes } = this;
    if (bytes[start] === code('"')) return endOfString(bytes, start);
    let depth = 0;
    let index = start;
    while (index < bytes.length) {
      const byte = bytes[index]!;
      if (byte === 0x22) {
        index = endOfString(bytes, index);
        continue;
      }
      const isClose = byte === 0x7d || byte === 0x5d;
      if (depth === 0 && (isClose || byte === 0x2c || isSpace(byte))) return index;
      if (byte === 0x7b || byte === 0x5b) depth++;
      else if (isClose && --depth === 0) return index + 1;
      index++;
    }
    return index;
  }

  /** Where each child starts. */
  *#scan(value: number): Steps<Uint32Array> {
    const { bytes } = this;
    let starts = new Uint32Array(64);
    let count = 0;
    let depth = 0;
    let isWaiting = true; // For the next child to start.
    let pause = value;
    for (let index = value + 1; index < bytes.length; ) {
      if (index >= pause) {
        yield;
        pause = index + 0x40000;
      }
      const byte = bytes[index]!;
      if (isSpace(byte)) {
        index++;
        continue;
      }
      const isClose = byte === 0x7d || byte === 0x5d;
      if (isClose && depth === 0) break;
      if (isWaiting) {
        if (count === starts.length) {
          const larger = new Uint32Array(count * 2);
          larger.set(starts);
          starts = larger;
        }
        starts[count++] = index;
        isWaiting = false;
      }
      if (byte === 0x22) {
        index = endOfString(bytes, index);
        continue;
      }
      if (byte === 0x7b || byte === 0x5b) depth++;
      else if (isClose) depth--;
      else if (byte === 0x2c && depth === 0) isWaiting = true;
      index++;
    }
    return starts.slice(0, count);
  }
}
