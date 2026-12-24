import { encode, Output } from "../core/bytes.ts";

type Part = { total: number; text: string };

/** Runs inside the page. Returns part of its JSON or XML, or nothing if it has neither. */
function readPart(start: number, size: number): Part | undefined {
  const page = globalThis as typeof globalThis & { devToolsHubText?: string | undefined };
  if (start === 0) {
    const type = document.contentType;
    const viewer = document.getElementById("webkit-xml-viewer-source-xml"); // Where Chrome keeps the original XML.
    let text: string | undefined;
    if (viewer) text = [...viewer.childNodes].map((node) => new XMLSerializer().serializeToString(node)).join("");
    else if (/[/+]xml$/.test(type) && type !== "application/xhtml+xml") text = new XMLSerializer().serializeToString(document);
    else if (/json|^text\/(?!html)/.test(type)) text = document.querySelector("pre")?.textContent ?? document.body?.innerText;
    page.devToolsHubText = text;
  }
  const text = page.devToolsHubText;
  if (text === undefined) return undefined;
  if (start + size >= text.length) page.devToolsHubText = undefined;
  return { total: text.length, text: text.slice(start, start + size) };
}

/** Reads a tab's JSON or XML in parts, because browsers limit the size of each message. */
export async function readPage(tabId: number): Promise<Uint8Array<ArrayBuffer> | undefined> {
  const size = 8_000_000;
  let output: Output | undefined;
  for (let start = 0, total = 1; start < total; start += size) {
    const [frame] = await chrome.scripting.executeScript({ target: { tabId }, func: readPart, args: [start, size] });
    const part = frame?.result;
    if (!part) return undefined;
    total = part.total;
    output ??= new Output(total);
    const bytes = encode(part.text);
    output.copy(bytes, 0, bytes.length);
  }
  return output?.finish();
}
