import { decode, encode, textStart } from "../core/bytes.ts";
import { detectLanguage, type Language } from "../core/format.ts";
import { search } from "../core/search.ts";
import type { FormatRequest, FormatResponse } from "../messages.ts";
import { find, run, save, setUpCopy } from "./dom.ts";
import { TextView, type Matches } from "./text-view.ts";
import { TreeView } from "./tree-view.ts";

/** Text larger than this is shown read-only, because editing it would be slow. */
const editLimit = 200_000;
const indents: Record<string, string | null> = { "2": "  ", "4": "    ", tab: "\t", minify: null };

const editor = find<HTMLTextAreaElement>("source");
const sourceRows = find("source-rows");
const resultRows = find("result-rows");
const treeRows = find("tree-rows");
const error = find<HTMLButtonElement>("format-error");
const loading = find("loading");
const indent = find<HTMLSelectElement>("indent");
const findField = find<HTMLInputElement>("find");
const findCount = find("find-count");
const textTab = find<HTMLButtonElement>("view-text");
const treeTab = find<HTMLButtonElement>("view-tree");

const sourceView = new TextView(sourceRows);
const resultView = new TextView(resultRows);
const treeView = new TreeView(treeRows);

let source: Uint8Array<ArrayBuffer> = new Uint8Array();
let result: Uint8Array<ArrayBuffer> | undefined;
let language: Language = "json";
let isLarge = false;
let wantsTree = localStorage.getItem("view") !== "text";
let worker: Worker | undefined;
let loadingTimer = 0;
let work = 0; // Goes up when there's newer work, so older results are ignored.

const showsTree = () => wantsTree && result !== undefined && language === "json";

export function setLoading(isLoading: boolean, message = "Formatting…"): void {
  find("loading-text").textContent = message;
  clearTimeout(loadingTimer);
  if (isLoading) loadingTimer = window.setTimeout(() => (loading.hidden = false), 150); // Short work shouldn't flash.
  else loading.hidden = true;
}

export const getSource = (): Uint8Array<ArrayBuffer> => source;

/** Replaces what's in the source pane. */
export async function setSource(bytes: Uint8Array<ArrayBuffer>): Promise<void> {
  isLarge = bytes.length > editLimit;
  find("read-only").hidden = !isLarge;
  editor.value = isLarge ? "" : decode(bytes, textStart(bytes));
  source = bytes;
  setLoading(true);
  await showSource(isLarge);
  await format();
}

/** Shows the source read-only or in the editor, which can't highlight matches. */
async function showSource(asRows: boolean): Promise<void> {
  editor.hidden = asRows;
  sourceRows.hidden = !asRows;
  await sourceView.show(asRows ? source : new Uint8Array());
}

function ask(request: FormatRequest): Promise<FormatResponse> {
  worker?.terminate(); // Whatever it's doing is out of date.
  const current = (worker = new Worker("worker.js", { type: "module" }));
  return new Promise((resolve) => {
    const done = (response: FormatResponse) => {
      current.terminate();
      if (worker === current) worker = undefined;
      resolve(response);
    };
    current.onmessage = ({ data }: MessageEvent<FormatResponse>) => done(data);
    current.onerror = () => done({ error: "This document couldn’t be formatted.", offset: undefined });
    current.postMessage(request);
  });
}

async function format(): Promise<void> {
  const number = ++work;
  const bytes = source;
  const isEmpty = !bytes.some((byte) => byte > 0x20);
  find("empty").hidden = !isEmpty;
  error.hidden = true;
  if (isEmpty) {
    worker?.terminate();
    result = undefined;
    setLoading(false);
    await showResult();
    return;
  }
  setLoading(true);
  language = detectLanguage(bytes);
  find("language").textContent = language.toUpperCase();
  const response = await ask({ bytes, language, indent: indents[indent.value]! });
  if (number !== work) return;
  if ("error" in response) {
    result = undefined;
    error.textContent = response.error;
    error.hidden = false;
    error.onclick = () => showPosition(response.offset);
  } else result = response.bytes;
  await showResult();
  if (number === work) setLoading(false);
}

async function showResult(): Promise<void> {
  const number = work;
  const hasResult = result !== undefined;
  for (const id of ["copy-result", "save-result"]) find<HTMLButtonElement>(id).disabled = !hasResult;
  if (!hasResult) find("language").textContent = "";
  await Promise.all([resultView.show(result ?? new Uint8Array(), language), treeView.show(hasResult && language === "json" ? source : undefined)]);
  if (number !== work) return;
  showView();
  await runSearch();
}

function showView(): void {
  const tree = showsTree();
  treeRows.hidden = find("tree-bar").hidden = !tree;
  resultRows.hidden = tree;
  treeTab.disabled = result !== undefined && language !== "json";
  treeTab.setAttribute("aria-pressed", String(tree || (wantsTree && !treeTab.disabled)));
  textTab.setAttribute("aria-pressed", String(!(tree || (wantsTree && !treeTab.disabled))));
}

function showPosition(offset: number | undefined): void {
  if (offset === undefined) return;
  if (isLarge) {
    sourceView.setMatches({ starts: Uint32Array.of(Math.min(offset, source.length - 1)), length: 1, current: 0 });
    sourceView.reveal(offset);
    return;
  }
  if (editor.hidden) void showSource(false);
  const position = decode(source, textStart(source), offset).replaceAll("\r\n", "\n").length;
  // A text area doesn't scroll to its selection, so measure the text before it in a copy.
  const copy = editor.cloneNode() as HTMLTextAreaElement;
  copy.removeAttribute("id");
  copy.className = "measure";
  copy.value = editor.value.slice(0, position);
  editor.after(copy);
  const top = copy.scrollHeight;
  copy.remove();
  editor.focus();
  editor.setSelectionRange(position, position + 1);
  editor.scrollTop = top - editor.clientHeight / 2;
}

// MARK: Finding text

let sourceMatches = new Uint32Array();
let resultMatches = new Uint32Array();
let currentMatch = -1;
let queryLength = 0;
let searching: AbortController | undefined;

async function runSearch(): Promise<void> {
  searching?.abort();
  const { signal } = (searching = new AbortController());
  const query = findField.value;
  queryLength = encode(query).length;
  treeView.setQuery(query);
  const inSource = await run(search(source, query), signal);
  const inResult = inSource && (await run(search(result ?? new Uint8Array(), query), signal));
  if (!inSource || !inResult) return;
  if (!isLarge) {
    const asRows = query !== "" && source.length > 0 && document.activeElement !== editor;
    if (asRows || !sourceRows.hidden) await showSource(asRows);
    if (signal.aborted) return;
  }
  sourceMatches = inSource;
  resultMatches = inResult;
  currentMatch = -1;
  showMatches();
  if (query && document.activeElement === findField) goToMatch(0);
}

const countMatches = () => (result && !showsTree() ? resultMatches.length : sourceMatches.length);

function showMatches(): void {
  const count = countMatches();
  findCount.textContent = !queryLength ? "" : !count ? "No matches" : `${(currentMatch + 1).toLocaleString()} of ${count.toLocaleString()}`;
  // Formatting can add or remove spaces, so the two sides can have different numbers of matches.
  const matches = (starts: Uint32Array): Matches => ({ starts, length: queryLength, current: Math.min(currentMatch, starts.length - 1) });
  if (!sourceRows.hidden) sourceView.setMatches(matches(sourceMatches));
  resultView.setMatches(matches(resultMatches));
}

function goToMatch(number: number): void {
  const count = countMatches();
  if (!count) return;
  currentMatch = (number + count) % count;
  showMatches();
  const inSource = sourceMatches[Math.min(currentMatch, sourceMatches.length - 1)];
  const inResult = resultMatches[Math.min(currentMatch, resultMatches.length - 1)];
  if (inSource !== undefined) {
    if (!sourceRows.hidden) sourceView.reveal(inSource);
    if (showsTree()) void treeView.reveal(inSource);
  }
  if (inResult !== undefined) resultView.reveal(inResult);
}

// MARK: Opening files

/** Files are usually UTF-8. A mark at the start says if they're UTF-16. */
async function openFile(file: File): Promise<void> {
  setLoading(true);
  try {
    let bytes = new Uint8Array(await file.arrayBuffer());
    const encoding = bytes[0] === 0xff && bytes[1] === 0xfe ? "utf-16le" : bytes[0] === 0xfe && bytes[1] === 0xff ? "utf-16be" : undefined;
    if (encoding) bytes = encode(new TextDecoder(encoding).decode(bytes));
    await setSource(bytes);
  } catch {
    setLoading(false);
    error.textContent = "This file couldn’t be opened.";
    error.hidden = false;
  }
}

export function showError(message: string): void {
  error.textContent = message;
  error.onclick = null;
  error.hidden = false;
}

export function setUpFormatter(): void {
  indent.value = localStorage.getItem("indent") ?? "2";
  if (!indent.value) indent.value = "2";
  indent.onchange = () => {
    localStorage.setItem("indent", indent.value);
    void format();
  };
  for (const [tab, tree] of [[textTab, false], [treeTab, true]] as const) {
    tab.onclick = () => {
      wantsTree = tree;
      localStorage.setItem("view", tree ? "tree" : "text");
      showView();
      showMatches();
    };
  }

  sourceRows.onclick = () => {
    if (isLarge || !getSelection()?.isCollapsed) return;
    void showSource(false);
    editor.focus();
  };

  let timer = 0;
  editor.oninput = () => {
    clearTimeout(timer);
    source = encode(editor.value);
    timer = window.setTimeout(() => {
      if (source.length > editLimit) void setSource(source);
      else void format();
    }, 200);
  };
  // A text area would freeze on a very large paste, so those skip it.
  document.addEventListener("paste", (event) => {
    const isInEditor = event.target === editor;
    if (find("formatter").hidden || (!isInEditor && event.target instanceof HTMLInputElement)) return;
    const file = event.clipboardData?.files[0];
    const text = event.clipboardData?.getData("text/plain") ?? "";
    if (!file && (!text || (isInEditor && text.length < editLimit / 2))) return;
    event.preventDefault();
    if (file && !text) void openFile(file);
    else if (isInEditor) void setSource(encode(editor.value.slice(0, editor.selectionStart) + text + editor.value.slice(editor.selectionEnd)));
    else void setSource(encode(text));
  });

  const picker = find<HTMLInputElement>("file");
  find("open-file").onclick = () => picker.click();
  picker.onchange = () => {
    if (picker.files?.[0]) void openFile(picker.files[0]);
    picker.value = "";
  };
  document.addEventListener("dragover", (event) => {
    if (event.dataTransfer?.types.includes("Files")) event.preventDefault();
  });
  document.addEventListener("drop", (event) => {
    const file = event.dataTransfer?.files[0];
    if (!file) return;
    event.preventDefault();
    location.hash = "formatter";
    void openFile(file);
  });
  find("clear").onclick = () => {
    void setSource(new Uint8Array());
    editor.focus();
  };

  setUpCopy(find<HTMLButtonElement>("copy-result"), () => result && new Blob([result], { type: "text/plain" }));
  find("save-result").onclick = () => result && save(result, `formatted.${language}`);

  let findTimer = 0;
  findField.oninput = () => {
    clearTimeout(findTimer);
    findTimer = window.setTimeout(() => void runSearch(), 120);
  };
  findField.onkeydown = (event) => {
    if (event.key === "Enter") goToMatch(currentMatch + (event.shiftKey ? -1 : 1));
    else if (event.key === "Escape") {
      findField.value = "";
      void runSearch();
    }
  };
  find("find-next").onclick = () => goToMatch(currentMatch + 1);
  find("find-previous").onclick = () => goToMatch(Math.max(currentMatch, 0) - 1);
  document.addEventListener("keydown", (event) => {
    if (find("formatter").hidden || !(event.metaKey || event.ctrlKey) || event.altKey) return;
    const key = event.key.toLowerCase();
    if (key === "f" && !event.shiftKey) findField.select(); // Chrome's own search only sees the rows on screen.
    else if (key === "g" && findField.value) goToMatch(currentMatch + (event.shiftKey ? -1 : 1));
    else return;
    event.preventDefault();
  });
  showView();
  void format();
}
