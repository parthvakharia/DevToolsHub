export const rowHeight = 20;
// Firefox can't make an element taller than about 17 million pixels, and Chrome about 33 million.
const tallest = 15_000_000;
const extra = 12; // Rows drawn above and below, so fast scrolling doesn't show gaps.

/** Shows only the rows on screen, however many there are. */
export class VirtualRows {
  readonly host: HTMLElement;
  readonly #space = document.createElement("div");
  readonly #layer = document.createElement("div");
  readonly #draw: (index: number) => { row: HTMLElement; remove?: () => void };
  readonly #drawn = new Map<number, { row: HTMLElement; remove?: () => void }>();
  #count = 0;
  #top = 0; // In rows' own pixels, which can be more than the element's.
  #expectedScroll = 0;

  constructor(host: HTMLElement, draw: (index: number) => { row: HTMLElement; remove?: () => void }) {
    this.host = host;
    this.#draw = draw;
    host.classList.add("rows");
    this.#layer.className = "layer";
    host.replaceChildren(this.#space, this.#layer);
    host.addEventListener("scroll", () => {
      if (Math.abs(host.scrollTop - this.#expectedScroll) >= 1) {
        this.#expectedScroll = host.scrollTop;
        this.#top = host.scrollTop / this.#ratio;
      }
      this.#update();
    });
    host.addEventListener("wheel", (event) => {
      if (this.#ratio === 1 || event.ctrlKey || !event.deltaY) return;
      event.preventDefault(); // Otherwise one notch would jump over many rows.
      host.scrollLeft += event.deltaX;
      this.#scrollTo(this.#top + event.deltaY * (event.deltaMode === 1 ? rowHeight : 1));
    }, { passive: false });
    host.addEventListener("keydown", (event) => {
      if (this.#ratio === 1 || event.metaKey || event.ctrlKey || event.altKey || event.defaultPrevented) return;
      const page = host.clientHeight - rowHeight;
      const distance = { ArrowDown: rowHeight, ArrowUp: -rowHeight, PageDown: page, PageUp: -page, " ": event.shiftKey ? -page : page }[event.key];
      if (distance === undefined) return;
      event.preventDefault();
      this.#scrollTo(this.#top + distance);
    });
    new ResizeObserver(() => this.#update()).observe(host);
  }

  /** How far the element scrolls for each pixel of rows. */
  get #ratio(): number {
    const full = this.#count * rowHeight;
    return full <= tallest ? 1 : (tallest - this.host.clientHeight) / (full - this.host.clientHeight);
  }

  get firstVisible(): number {
    return Math.floor(this.#top / rowHeight);
  }

  setCount(count: number, { keepPosition = false } = {}): void {
    this.#count = count;
    this.#space.style.height = `${Math.min(count * rowHeight, tallest)}px`;
    this.redraw();
    this.#scrollTo(keepPosition ? this.#top : 0);
    if (!keepPosition) this.host.scrollLeft = 0;
  }

  redraw(): void {
    for (const index of [...this.#drawn.keys()]) this.#remove(index);
    this.#update();
  }

  /** Scrolls only if the row isn't already comfortably on screen. */
  reveal(index: number, { center = true } = {}): void {
    const top = index * rowHeight;
    const height = this.host.clientHeight;
    const margin = center ? rowHeight : 0;
    if (top >= this.#top + margin && top + rowHeight <= this.#top + height - margin) return;
    this.#scrollTo(center ? top - height / 2 : top < this.#top ? top : top + rowHeight - height);
  }

  #scrollTo(top: number): void {
    this.#top = Math.max(0, Math.min(top, this.#count * rowHeight - this.host.clientHeight));
    this.host.scrollTop = this.#top * this.#ratio;
    this.#expectedScroll = this.host.scrollTop;
    this.#update();
  }

  #remove(index: number): void {
    const drawn = this.#drawn.get(index)!;
    drawn.remove?.();
    drawn.row.remove();
    this.#drawn.delete(index);
  }

  #update(): void {
    const height = this.host.clientHeight;
    const first = Math.max(0, this.firstVisible - extra);
    const last = height ? Math.min(this.#count, Math.ceil((this.#top + height) / rowHeight) + extra) : 0;
    for (const index of [...this.#drawn.keys()]) if (index < first || index >= last) this.#remove(index);
    const offset = this.host.scrollTop - this.#top;
    for (let index = first; index < last; index++) {
      let drawn = this.#drawn.get(index);
      if (!drawn) {
        drawn = this.#draw(index);
        this.#drawn.set(index, drawn);
        this.#layer.append(drawn.row);
      }
      drawn.row.style.transform = `translateY(${index * rowHeight + offset}px)`;
    }
  }
}
