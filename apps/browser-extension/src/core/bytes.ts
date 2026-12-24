/** A mistake in what the user entered, with a message to show them. */
export class ToolError extends Error {
  /** Where it is in the text, in bytes. */
  readonly offset: number | undefined;
  constructor(message: string, offset?: number) {
    super(message);
    this.offset = offset;
  }
}

const encoder = new TextEncoder();
const decoder = new TextDecoder("utf-8", { ignoreBOM: true });

export const encode = (text: string): Uint8Array<ArrayBuffer> => encoder.encode(text);
export const decode = (bytes: Uint8Array, start = 0, end = bytes.length): string => decoder.decode(bytes.subarray(start, end));

/** The code of an ASCII character. */
export const code = (character: string): number => character.charCodeAt(0);

export const isSpace = (byte: number): boolean => byte === 0x20 || byte === 0x0a || byte === 0x0d || byte === 0x09;
export const isContinuation = (byte: number): boolean => (byte & 0xc0) === 0x80;

/** Skips the invisible mark some Windows apps put at the start of a file. */
export const textStart = (bytes: Uint8Array): number => (bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf ? 3 : 0);

export function errorAt(kind: string, reason: string, bytes: Uint8Array, offset: number): ToolError {
  let line = 1;
  let column = 1;
  for (let index = textStart(bytes); index < offset; index++) {
    if (bytes[index] === 0x0a) {
      line++;
      column = 1;
    } else if (!isContinuation(bytes[index]!)) column++;
  }
  return new ToolError(`Invalid ${kind} near line ${line}, column ${column}. ${reason}`, offset);
}

/** Bytes that grow as they're written. */
export class Output {
  #bytes: Uint8Array<ArrayBuffer>;
  #size = 0;

  constructor(capacity: number) {
    this.#bytes = new Uint8Array(Math.max(capacity, 64));
  }

  get size(): number {
    return this.#size;
  }

  #reserve(count: number): void {
    const needed = this.#size + count;
    if (needed <= this.#bytes.length) return;
    const larger = new Uint8Array(Math.max(needed, Math.ceil(this.#bytes.length * 1.5)));
    larger.set(this.#bytes.subarray(0, this.#size));
    this.#bytes = larger;
  }

  put(byte: number): void {
    if (this.#size === this.#bytes.length) this.#reserve(1);
    this.#bytes[this.#size++] = byte;
  }

  copy(source: Uint8Array, start: number, end: number): void {
    const count = end - start;
    this.#reserve(count);
    // A loop is faster than set() for the short pieces that most documents are made of.
    if (count < 64) for (let index = start; index < end; index++) this.#bytes[this.#size++] = source[index]!;
    else {
      this.#bytes.set(source.subarray(start, end), this.#size);
      this.#size += count;
    }
  }

  newLine(indent: Uint8Array, depth: number): void {
    this.put(0x0a);
    for (let level = 0; level < depth; level++) for (let index = 0; index < indent.length; index++) this.put(indent[index]!);
  }

  finish(): Uint8Array<ArrayBuffer> {
    return new Uint8Array(this.#bytes.buffer.transfer(this.#size));
  }
}

/** Long work that can stop part way, so the page stays responsive. */
export type Steps<Result> = Generator<void, Result>;

export function finish<Result>(steps: Steps<Result>): Result {
  for (;;) {
    const step = steps.next();
    if (step.done) return step.value;
  }
}
