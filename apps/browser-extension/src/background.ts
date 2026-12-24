import { panelKey, type OpenRequest } from "./messages.ts";
import { openPanel, restorePlace } from "./panel.ts";
import type { Tool } from "./tools.ts";

/** The tools that make sense for text on a page. */
const menus: Partial<Record<Tool, string>> = {
  formatter: "Format as JSON or XML",
  jwt: "Decode JWT",
  base64: "Decode Base64",
  url: "Decode URL",
  timestamp: "Convert timestamp",
  color: "Convert color",
  hash: "Hash",
  text: "Sort, dedupe or change case",
  qr: "Make QR code",
};

chrome.runtime.onInstalled.addListener(async () => {
  await chrome.contextMenus.removeAll();
  for (const [id, title] of Object.entries(menus)) chrome.contextMenus.create({ id, title, contexts: ["selection"] });
});

chrome.runtime.onInstalled.addListener(restorePlace);
chrome.runtime.onStartup.addListener(restorePlace);

/**
 * Opens the app where it was last used. Browsers open the panel only directly after a click, so
 * there's no time to look up where that was. Instead, the panel is off while the app uses tabs.
 */
async function openApp(from: chrome.tabs.Tab, request: OpenRequest | Promise<OpenRequest>): Promise<void> {
  const isPanelOpen = await openPanel(from.windowId).then(() => true, () => false);
  if (isPanelOpen) {
    await chrome.storage.session.set({ [panelKey(from.windowId)]: await request });
    return;
  }
  const key = crypto.randomUUID();
  await chrome.storage.session.set({ [key]: await request });
  await chrome.tabs.create({ url: `app.html?request=${key}`, index: from.index + 1, openerTabId: from.id!, windowId: from.windowId });
}

// The app reads the document itself, because it can be too large for a message.
chrome.action.onClicked.addListener((tab) => openApp(tab, { id: crypto.randomUUID(), kind: "page", tabId: tab.id! }));

chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (tab) void openApp(tab, readSelection(info, tab));
});

async function readSelection(info: chrome.contextMenus.OnClickData, tab: chrome.tabs.Tab): Promise<OpenRequest> {
  let text = info.selectionText ?? "";
  try {
    // Unlike selectionText, this keeps line breaks.
    const [result] = await chrome.scripting.executeScript({
      target: { tabId: tab.id!, frameIds: [info.frameId ?? 0] },
      func: () => getSelection()?.toString(),
    });
    text = result?.result || text;
  } catch {} // Some pages don't allow scripts.
  return { id: crypto.randomUUID(), kind: "selection", tool: info.menuItemId as Tool, text };
}
