import { JSONTree, type Path } from "../core/tree.ts";
import { element, find, run, setUpCopy } from "./dom.ts";
import { paint } from "./highlights.ts";
import { VirtualRows } from "./virtual-rows.ts";

const isSame = (first: Path, second: Path): boolean => first.length === second.length && first.every((item, index) => item === second[index]);

export class TreeView {
  readonly #rows: VirtualRows;
  readonly #path = find("tree-path");
  #tree: JSONTree | undefined;
  #selected: Path = [];
  #query = "";
  #isWorking = false;

  constructor(host: HTMLElement) {
    this.#rows = new VirtualRows(host, (index) => this.#draw(index));
    host.addEventListener("keydown", (event) => this.#onKey(event));
    const selectedRow = () => {
      const index = this.#tree?.indexOf(this.#selected);
      return index === undefined ? undefined : this.#tree!.row(index);
    };
    setUpCopy(find<HTMLButtonElement>("copy-path"), () => this.#tree?.pathText(this.#selected));
    setUpCopy(find<HTMLButtonElement>("copy-value"), () => {
      const row = selectedRow();
      if (!row) return undefined;
      const text = this.#tree!.valueText(row);
      return row.kind === "string" ? (JSON.parse(text) as string) : text;
    });
  }

  async show(bytes: Uint8Array | undefined): Promise<void> {
    const tree = bytes && new JSONTree(bytes);
    this.#tree = tree;
    this.#selected = [];
    this.#rows.setCount(0);
    if (!tree) return;
    await run(tree.open([]));
    if (this.#tree !== tree) return;
    this.#rows.setCount(tree.rowCount);
    this.#select([], false);
  }

  setQuery(query: string): void {
    this.#query = query.toLowerCase();
    this.#rows.redraw();
  }

  async reveal(offset: number): Promise<void> {
    const tree = this.#tree;
    if (!tree) return;
    const path = await run(tree.reveal(offset));
    if (this.#tree !== tree || !path) return;
    this.#rows.setCount(tree.rowCount, { keepPosition: true });
    this.#select(path);
  }

  #select(path: Path, scroll = true, center = true): void {
    this.#selected = path;
    this.#path.textContent = this.#path.title = this.#tree!.pathText(path);
    this.#rows.redraw();
    const index = this.#tree!.indexOf(path);
    if (scroll && index !== undefined) this.#rows.reveal(index, { center });
  }

  async #toggle(path: Path, open: boolean): Promise<void> {
    const tree = this.#tree!;
    if (this.#isWorking) return;
    this.#isWorking = true;
    try {
      if (open) await run(tree.open(path));
      else tree.close(path);
    } finally {
      this.#isWorking = false;
    }
    if (this.#tree !== tree) return;
    this.#rows.setCount(tree.rowCount, { keepPosition: true });
    this.#select(path, true, false);
  }

  #onKey(event: KeyboardEvent): void {
    const tree = this.#tree;
    const index = tree?.indexOf(this.#selected);
    if (!tree || index === undefined || event.metaKey || event.ctrlKey || event.altKey) return;
    const row = tree.row(index);
    const canOpen = row.kind === "object" || row.kind === "array";
    const move = (to: number) => this.#select(tree.row(Math.max(0, Math.min(tree.rowCount - 1, to))).path, true, false);
    switch (event.key) {
      case "ArrowDown": move(index + 1); break;
      case "ArrowUp": move(index - 1); break;
      case "Home": move(0); break;
      case "End": move(tree.rowCount - 1); break;
      case "ArrowRight":
        if (canOpen && row.childCount === undefined) void this.#toggle(row.path, true);
        else if (row.childCount) move(index + 1);
        break;
      case "ArrowLeft":
        if (row.childCount !== undefined) void this.#toggle(row.path, false);
        else if (row.path.length) this.#select(row.path.slice(0, -1), true, false);
        break;
      case "Enter":
      case " ":
        if (canOpen) void this.#toggle(row.path, row.childCount === undefined);
        break;
      default: return;
    }
    event.preventDefault();
  }

  #draw(index: number): { row: HTMLElement; remove: () => void } {
    const item = this.#tree!.row(index);
    const { path, key, kind, childCount } = item;
    const isOpen = childCount !== undefined;
    const canOpen = kind === "object" || kind === "array";
    const row = element("div", "row tree-row");
    row.classList.toggle("selected", isSame(path, this.#selected));
    row.style.paddingLeft = `${8 + path.length * 16}px`;
    row.setAttribute("role", "treeitem");
    row.ariaLevel = String(path.length + 1);
    if (canOpen) row.ariaExpanded = String(isOpen);

    const arrow = element("span", canOpen ? "arrow" : "arrow none");
    arrow.classList.toggle("open", isOpen);
    row.append(arrow);
    if (key) row.append(element("span", "key", key.slice(1, -1)), ": ");
    else if (path.length) row.append(element("span", "index", String(path.at(-1))), ": ");
    if (canOpen) {
      const [open, close] = kind === "object" ? "{}" : "[]";
      const unit = kind === "object" ? (childCount === 1 ? "key" : "keys") : childCount === 1 ? "item" : "items";
      row.append(element("span", "muted", isOpen ? `${open}${close}  ${childCount.toLocaleString()} ${unit}` : `${open}…${close}`));
    } else row.append(element("span", kind, this.#tree!.preview(item)));

    row.onclick = (event) => {
      if (canOpen && (event.target === arrow || event.detail === 2)) void this.#toggle(path, !isOpen);
      else this.#select(path, false);
    };
    const removers = this.#query ? [...row.querySelectorAll("span")].map((span) => this.#paintMatches(span)) : [];
    return { row, remove: () => removers.forEach((remove) => remove()) };
  }

  #paintMatches(span: HTMLElement): () => void {
    if (!span.firstChild) return () => {};
    const text = span.textContent!.toLowerCase();
    const spans = [];
    for (let start = text.indexOf(this.#query); start >= 0; start = text.indexOf(this.#query, start + this.#query.length)) {
      spans.push({ style: "match" as const, start, end: start + this.#query.length });
    }
    return paint(span.firstChild, spans);
  }
}
