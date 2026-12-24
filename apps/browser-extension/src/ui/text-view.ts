import { decode } from "../core/bytes.ts";
import type { Language } from "../core/format.ts";
import { findRows, lastAtOrBefore } from "../core/rows.ts";
import { element, run } from "./dom.ts";
import { colors, paint, type Span } from "./highlights.ts";
import { VirtualRows } from "./virtual-rows.ts";

export type Matches = { starts: Uint32Array; length: number; current: number };
const none: Matches = { starts: new Uint32Array(), length: 0, current: -1 };

/** Read-only text of any size. */
export class TextView {
  readonly #rows: VirtualRows;
  #bytes: Uint8Array = new Uint8Array();
  #starts = Uint32Array.of(0);
  #language: Language | undefined;
  #matches = none;
  #columns = 0;
  #wrapping: AbortController | undefined;

  constructor(host: HTMLElement) {
    this.#rows = new VirtualRows(host, (index) => this.#draw(index));
    let timer = 0;
    new ResizeObserver(() => {
      clearTimeout(timer);
      timer = window.setTimeout(() => {
        if (this.#bytes.length && this.#findColumns() !== this.#columns) void this.#wrap(this.#starts[this.#rows.firstVisible] ?? 0);
      }, 150);
    }).observe(host);
  }

  async show(bytes: Uint8Array, language?: Language): Promise<void> {
    this.#bytes = bytes;
    this.#language = language;
    this.#matches = none;
    this.#starts = Uint32Array.of(0);
    this.#rows.setCount(0);
    if (bytes.length) await this.#wrap(0);
  }

  setMatches(matches: Matches = none): void {
    this.#matches = matches;
    this.#rows.redraw();
  }

  reveal(offset: number): void {
    this.#rows.reveal(lastAtOrBefore(this.#starts, offset));
  }

  #findColumns(): number {
    const { host } = this.#rows;
    const ruler = element("span", "ruler", "0".repeat(100));
    host.append(ruler);
    const width = ruler.getBoundingClientRect().width / 100;
    ruler.remove();
    return host.clientWidth ? Math.max(20, Math.floor((host.clientWidth - 24) / width)) : 100;
  }

  async #wrap(keepOffset: number): Promise<void> {
    this.#wrapping?.abort();
    const wrapping = (this.#wrapping = new AbortController());
    const columns = this.#findColumns();
    const starts = await run(findRows(this.#bytes, columns), wrapping.signal);
    if (!starts) return;
    this.#columns = columns;
    this.#starts = starts;
    this.#rows.setCount(starts.length);
    if (keepOffset) this.reveal(keepOffset);
  }

  #draw(index: number): { row: HTMLElement; remove: () => void } {
    const start = this.#starts[index]!;
    const end = this.#starts[index + 1] ?? this.#bytes.length;
    const text = decode(this.#bytes, start, end).replace(/\r?\n$/, "");
    const row = element("div", "row", text);
    if (!row.firstChild) return { row, remove: () => {} };
    return { row, remove: paint(row.firstChild, [...this.#colors(start, text), ...this.#matchSpans(start, end)]) };
  }

  #colors(start: number, text: string): Span[] {
    if (!this.#language) return [];
    // A wrapped row can begin inside some text, so look back to where the line starts.
    let lineStart = start;
    while (lineStart > 0 && this.#bytes[lineStart - 1] !== 0x0a) if (start - --lineStart > 5000) return [];
    const before = decode(this.#bytes, lineStart, start);
    return colors(before + text, this.#language)
      .map(({ style, start, end }) => ({ style, start: Math.max(0, start - before.length), end: Math.min(text.length, end - before.length) }))
      .filter(({ start, end }) => start < end);
  }

  #matchSpans(start: number, end: number): Span[] {
    const { starts, length, current } = this.#matches;
    const spans: Span[] = [];
    const position = (offset: number) => decode(this.#bytes, start, Math.max(start, Math.min(offset, end))).length;
    for (let index = Math.max(0, lastAtOrBefore(starts, start)); index < starts.length && starts[index]! < end; index++) {
      const from = starts[index]!;
      if (from + length > start) spans.push({ style: index === current ? "current" : "match", start: position(from), end: position(from + length) });
    }
    return spans;
  }
}
