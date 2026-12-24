/** Where the app opens. */
export type Place = "panel" | "tab";

/** Firefox calls its panel a sidebar. TypeScript only knows Chrome's, which Edge has too. */
const sidebar = (chrome as typeof chrome & { sidebarAction?: { open(): Promise<void>; close(): Promise<void> } }).sidebarAction;
export const isFirefox = sidebar !== undefined;

export async function usePlace(place: Place): Promise<void> {
  if (sidebar) {
    // Firefox can't turn its sidebar off, so openPanel checks this. It has to be read without waiting.
    localStorage.setItem("place", place);
    return;
  }
  await chrome.storage.local.set({ place });
  await chrome.sidePanel.setOptions({ path: "app.html?panel", enabled: place === "panel" });
}

/** Browsers forget about settings they don't store, so this runs when they start. */
export async function restorePlace(): Promise<void> {
  if (sidebar) return; // It reads the stored place each time.
  const { place } = await chrome.storage.local.get<{ place?: Place }>("place");
  await usePlace(place ?? "panel");
}

/** Fails if the app uses tabs. Browsers allow this only directly after a click, so don't wait for anything first. */
export async function openPanel(windowId: number): Promise<void> {
  if (!sidebar) return chrome.sidePanel.open({ windowId });
  if (localStorage.getItem("place") === "tab") throw new Error("The app uses tabs.");
  if (chrome.extension.getViews({ type: "sidebar" as chrome.extension.ViewType, windowId }).length) return; // Opening it again would reload it and lose the work in it.
  await sidebar.open();
}

/** Closes the panel from inside it. Firefox allows this only directly after a click. */
export async function closePanel(): Promise<void> {
  if (sidebar) await sidebar.close();
  else window.close();
}

export async function switchToPanel(windowId: number): Promise<void> {
  const ready = usePlace("panel");
  if (!sidebar) await ready; // Firefox wouldn't count this as directly after the click.
  await openPanel(windowId);
}
