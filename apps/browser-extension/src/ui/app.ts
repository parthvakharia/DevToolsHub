import { encode } from "../core/bytes.ts";
import { panelKey, type OpenRequest } from "../messages.ts";
import { isFirefox } from "../panel.ts";
import { tools, type Tool } from "../tools.ts";
import { setBase64, setJWT, setUpDecoders } from "./decoders.ts";
import { element, find, picker } from "./dom.ts";
import { setText } from "./fields.ts";
import { setLoading, setSource, setUpFormatter, showError } from "./formatter.ts";
import { place, setUpMove, takeOver } from "./move.ts";
import { readPage } from "./page-reader.ts";
import { setHashFile } from "./tools/hash.ts";
import { setUpTools } from "./tools/index.ts";

/** Where to start typing in each tool. */
const fields: Record<Tool, string> = {
  formatter: "source",
  jwt: "jwt-source",
  base64: "base64-source",
  uuid: "uuid-generate",
  password: "password-generate",
  diff: "diff-left",
  timestamp: "timestamp-source",
  regex: "regex-pattern",
  hash: "hash-source",
  url: "url-source",
  cron: "cron-source",
  color: "color-source",
  text: "text-source",
  qr: "qr-source",
};
const isTool = (name: string | null): name is Tool => name !== null && Object.hasOwn(tools, name);

function setUpNavigation(): void {
  const menu = picker("tool-menu");
  for (const [id, name] of Object.entries(tools)) {
    const link = element("a", "", name);
    link.href = `#${id}`;
    document.querySelector("nav")!.append(link);
    menu.add(new Option(name, id));
  }
  menu.onchange = () => (location.hash = menu.value);
}

function showTool(): void {
  const hash = location.hash.slice(1);
  const last = localStorage.getItem("tool");
  const tool = isTool(hash) ? hash : isTool(last) ? last : "formatter";
  localStorage.setItem("tool", tool);
  picker("tool-menu").value = tool;
  for (const id of Object.keys(tools)) find(id).hidden = id !== tool;
  for (const link of document.querySelectorAll("nav a")) {
    if (link.getAttribute("href") === `#${tool}`) link.setAttribute("aria-current", "page");
    else link.removeAttribute("aria-current");
  }
  document.title = `${tools[tool]} – DevTools Hub`;
  find(fields[tool]).focus();
}

async function start(): Promise<void> {
  const requestKey = new URLSearchParams(location.search).get("request");
  if (requestKey) history.replaceState(null, "", location.pathname + location.hash);
  setUpFormatter();
  setUpDecoders();
  setUpTools();
  setUpNavigation();
  showTool();
  const { id: windowId } = await chrome.windows.getCurrent();
  setUpMove(windowId!);

  const key = place === "panel" ? panelKey(windowId!) : requestKey;
  if (!key) return;
  // The panel stays open, so more requests can arrive.
  if (place === "panel") {
    chrome.storage.session.onChanged.addListener((changes) => {
      if (changes[key]?.newValue) void takeRequest(key);
    });
  }
  await takeRequest(key);
}

let lastRequest = "";

async function takeRequest(key: string): Promise<void> {
  const request = (await chrome.storage.session.get(key))[key] as OpenRequest | undefined;
  if (!request || request.id === lastRequest) return;
  lastRequest = request.id;
  await chrome.storage.session.remove(key);
  find("moved").hidden = true;
  if (request.kind === "page") await openPage(request.tabId);
  else if (request.kind === "move") takeOver(request.id);
  else {
    location.hash = request.tool;
    if (request.tool === "jwt") setJWT(request.text);
    else if (request.tool === "base64") setBase64(request.text);
    else if (request.tool === "formatter") await setSource(encode(request.text));
    else {
      if (request.tool === "hash") setHashFile(undefined);
      // Spaces around a word are part of the selection, but not of a URL or a color.
      setText(request.tool, fields[request.tool], request.tool === "hash" || request.tool === "text" ? request.text : request.text.trim());
    }
  }
}

async function openPage(tabId: number): Promise<void> {
  let bytes: Uint8Array<ArrayBuffer> | undefined;
  setLoading(true, "Reading the page…");
  try {
    bytes = await readPage(tabId);
  } catch {
    // Browsers don't let extensions read some pages, such as settings and new tabs.
    const tab = await chrome.tabs.get(tabId).catch(() => undefined);
    if (!tab?.url || !/^(https?|file):/.test(tab.url) || (!isFirefox && !tab.url.startsWith("file:"))) return;
    location.hash = "formatter";
    showError(
      isFirefox
        ? "Firefox doesn’t let extensions read this page. If it shows JSON, click Raw Data and then Copy on the page, and paste it here."
        : "To read files you open in the browser, turn on “Allow access to file URLs” for DevTools Hub on the browser’s extensions page, or drop the file here.",
    );
    return;
  } finally {
    setLoading(false);
  }
  if (!bytes) return; // Keeps what's already here, because the page has no JSON or XML.
  location.hash = "formatter";
  await setSource(bytes);
}

addEventListener("hashchange", showTool);
void start();
