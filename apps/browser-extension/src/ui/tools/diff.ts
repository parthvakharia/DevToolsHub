import type { DiffItem, DiffLine } from "../../core/diff.ts";
import { area, button, element, find, input, messageOf } from "../dom.ts";
import { Job } from "../jobs.ts";

const job = new Job("diff");
const pageSize = 1000;
let items: DiffItem[] = [];
let shown = 0;
let timer = 0;

export async function showDiff(): Promise<void> {
  const [left, right] = [area("diff-left").value, area("diff-right").value];
  const show = (note: string, removed = 0, added = 0, found: DiffItem[] = []) => {
    find("diff-note").textContent = note;
    find("diff-note").hidden = !note;
    find("diff-removed").textContent = removed ? `${removed.toLocaleString()} removed` : "";
    find("diff-added").textContent = added ? `${added.toLocaleString()} added` : "";
    items = found;
    shown = 0;
    find("diff-rows").replaceChildren();
    find("diff-rows").className = input("diff-inline").checked ? "inline" : "";
    showMore();
  };
  if (!left && !right) {
    job.stop();
    show("Add text on both sides to compare.");
    return;
  }
  try {
    const options = { ignoresSpaces: input("diff-spaces").checked, ignoresCase: input("diff-case").checked };
    const result = await job.run({ left, right, options, context: input("diff-only-changes").checked ? 3 : undefined, inline: input("diff-inline").checked });
    if (!result) return;
    const { removed, added } = result;
    if (removed || added) show("", removed, added, result.items);
    else show("No differences.");
  } catch (error) {
    show(messageOf(error));
  }
}

/** Adds the next rows, because many thousands at once would be slow. */
function showMore(): void {
  const isInline = input("diff-inline").checked;
  find("diff-rows").append(...items.slice(shown, shown + pageSize).map((item) => makeRow(item, isInline)));
  shown = Math.min(shown + pageSize, items.length);
  const left = items.length - shown;
  button("diff-more").hidden = !left;
  button("diff-more").textContent = `Show more (${left.toLocaleString()} left)`;
}

function makeRow(item: DiffItem, isInline: boolean): HTMLElement {
  if (typeof item === "number") return element("div", "diff-gap", `${item.toLocaleString()} unchanged lines`);
  const { left, right, isSame } = item;
  const row = element("div", `diff-row${isInline ? "" : " side"}`);
  if (isInline) row.append(makeLine(left ?? right, [left?.number, right?.number], isSame ? "" : left ? "removed" : "added"));
  else row.append(makeLine(left, [left?.number], isSame ? "" : "removed"), makeLine(right, [right?.number], isSame ? "" : "added"));
  return row;
}

function makeLine(line: DiffLine | undefined, numbers: (number | undefined)[], change: "" | "removed" | "added"): HTMLElement {
  const made = element("div", `diff-line ${line ? change : "missing"}`);
  // The sign means color isn't the only clue.
  const sign = element("b", "", !line || !change ? "" : change === "removed" ? "−" : "+");
  const text = element("span");
  let room = 5000; // A line of many thousands of characters would freeze the page.
  for (const span of line?.spans ?? []) {
    const part = span.text.slice(0, room);
    text.append(span.isChanged ? element("mark", "", part) : part);
    room -= span.text.length;
    if (room < 0) {
      text.append("… (long line, rest not shown)");
      break;
    }
  }
  made.append(...numbers.map((number) => element("i", "", number ? String(number) : "")), sign, text);
  return made;
}

export function setUpDiff(): void {
  const main = find("diff");
  input("diff-side").checked = innerWidth > 760;
  input("diff-inline").checked = !input("diff-side").checked;
  main.oninput = (event) => {
    clearTimeout(timer);
    timer = window.setTimeout(() => void showDiff(), event.target instanceof HTMLTextAreaElement ? 200 : 0);
  };
  button("diff-swap").onclick = () => {
    const [left, right] = [area("diff-left"), area("diff-right")];
    [left.value, right.value] = [right.value, left.value];
    void showDiff();
  };
  button("diff-more").onclick = showMore;
  main.ondrop = async (event) => {
    const file = event.dataTransfer?.files[0];
    if (!file) return;
    event.preventDefault();
    event.stopPropagation(); // Other tools send files to the formatter.
    const side = (event.target as Element).closest("section")?.querySelector<HTMLTextAreaElement>("textarea");
    (side ?? area(area("diff-left").value ? "diff-right" : "diff-left")).value = await file.text();
    void showDiff();
  };
  void showDiff();
}
