import { ToolError, type Steps } from "../core/bytes.ts";

export function find<Type extends HTMLElement = HTMLElement>(id: string): Type {
  return document.getElementById(id) as Type;
}

export function element<Name extends keyof HTMLElementTagNameMap>(name: Name, className = "", text = ""): HTMLElementTagNameMap[Name] {
  const made = document.createElement(name);
  if (className) made.className = className;
  if (text) made.textContent = text;
  return made;
}

export const input = (id: string): HTMLInputElement => find<HTMLInputElement>(id);
export const area = (id: string): HTMLTextAreaElement => find<HTMLTextAreaElement>(id);
export const picker = (id: string): HTMLSelectElement => find<HTMLSelectElement>(id);
export const button = (id: string): HTMLButtonElement => find<HTMLButtonElement>(id);

export const messageOf = (error: unknown): string => (error instanceof ToolError ? error.message : "Something went wrong.");

/** Shows a message, or hides the element when there's none. */
export function showMessage(id: string, message = ""): void {
  find(id).textContent = message;
  find(id).hidden = !message;
}

/** Shows names and values, with a Copy button for each value unless told otherwise. */
export function showRows(id: string, rows: (readonly [name: string, value: string])[], canCopy = true): void {
  const list = find(id);
  // Changes only the text when it can, so a value that changes every second can still be copied.
  if (list.childElementCount !== rows.length * 2) {
    list.replaceChildren(
      ...rows.flatMap(() => {
        const row = element("dd");
        const value = element("span", canCopy ? "value" : "");
        row.append(value);
        if (canCopy) {
          const copy = element("button", "", "Copy");
          setUpCopy(copy, () => value.textContent ?? undefined);
          row.append(copy);
        }
        return [element("dt"), row];
      }),
    );
  }
  rows.forEach(([name, value], index) => {
    const label = list.children[index * 2]!;
    const shown = list.children[index * 2 + 1]!.firstElementChild!;
    if (label.textContent !== name) label.textContent = name;
    if (shown.textContent !== value) shown.textContent = value;
    if (canCopy) list.children[index * 2 + 1]!.lastElementChild!.setAttribute("aria-label", `Copy ${name}`);
  });
}

/** Runs `work` every second while the tool is on screen. */
export function everySecond(tool: string, work: () => void): void {
  setInterval(() => {
    if (!document.hidden && !find(tool).hidden) work();
  }, 1000);
}

/** Runs long work in short turns. Returns undefined if it was stopped. */
export async function run<Result>(steps: Steps<Result>, signal?: AbortSignal): Promise<Result | undefined> {
  let turnEnd = performance.now() + 10;
  for (;;) {
    if (signal?.aborted) return undefined;
    const step = steps.next();
    if (step.done) return step.value;
    if (performance.now() < turnEnd) continue;
    await new Promise<void>((resolve) => {
      const channel = new MessageChannel(); // Unlike a timer, this has no minimum wait.
      channel.port1.onmessage = () => {
        channel.port1.close();
        resolve();
      };
      channel.port2.postMessage(null);
    });
    turnEnd = performance.now() + 10;
  }
}

/** Copies when clicked, and says so on the button. */
export function setUpCopy(button: HTMLButtonElement, getText: () => string | Blob | Promise<Blob> | undefined): void {
  const label = button.textContent!;
  let timer = 0;
  button.onclick = async () => {
    const text = getText();
    if (text === undefined) return;
    try {
      if (typeof text === "string") await navigator.clipboard.writeText(text);
      else {
        const blob = await text;
        await navigator.clipboard.write([new ClipboardItem({ [blob.type]: blob })]);
      }
      button.textContent = "Copied";
    } catch {
      button.textContent = "Couldn’t copy";
    }
    clearTimeout(timer);
    timer = window.setTimeout(() => (button.textContent = label), 1500);
  };
}

export function save(bytes: Uint8Array<ArrayBuffer>, name: string): void {
  const link = element("a");
  link.href = URL.createObjectURL(new Blob([bytes]));
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 60_000);
}
