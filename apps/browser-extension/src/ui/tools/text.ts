import { textCases, type TextAction, type TextCase, type TextSplit } from "../../core/text.ts";
import { area, button, find, input, messageOf, picker, setUpCopy, showMessage } from "../dom.ts";
import { Job } from "../jobs.ts";

const job = new Job("text");
let timer = 0;

export async function showText(): Promise<void> {
  const text = area("text-source").value;
  const action = picker("text-action").value as TextAction;
  picker("text-order").hidden = find("text-sort-case-label").hidden = action !== "sort";
  find("text-dedupe-case-label").hidden = action !== "removeDuplicates";
  picker("text-case").hidden = action !== "changeCase";
  button("text-again").hidden = action !== "shuffle";
  const split = picker("text-split").value as TextSplit;
  const ignoreCase = input(action === "sort" ? "text-sort-case" : "text-dedupe-case").checked;
  const options = { action, split, ignoreCase, descending: picker("text-order").value === "down", textCase: picker("text-case").value as TextCase };
  try {
    const output = await job.run({ text, options });
    if (!output) return;
    const { characters, words, lines, bytes } = output.stats;
    const count = (number: number, name: string) => `${number.toLocaleString()} ${name}${number === 1 ? "" : "s"}`;
    find("text-stats").textContent = [count(characters, "character"), count(words, "word"), count(lines, "line"), count(bytes, "byte")].join(" · ");
    show(output.result.text, text && output.result.summary);
    picker("text-split").options[0]!.textContent = split === "auto" && text ? `Auto (${output.result.splitBy})` : "Auto";
  } catch (error) {
    show("", "", messageOf(error));
  }
}

function show(result: string, summary: string, message = ""): void {
  area("text-result").value = result;
  find("text-summary").textContent = summary;
  showMessage("text-error", message);
  button("copy-text").disabled = !result;
  button("text-use").disabled = result === area("text-source").value;
}

export function setUpText(): void {
  for (const [value, name] of Object.entries(textCases)) picker("text-case").add(new Option(name, value));
  find("text").oninput = () => {
    clearTimeout(timer);
    timer = window.setTimeout(() => void showText(), area("text-source").value.length > 20_000 ? 250 : 0);
  };
  button("text-again").onclick = () => void showText();
  button("text-use").onclick = () => {
    area("text-source").value = area("text-result").value;
    void showText();
  };
  setUpCopy(button("copy-text"), () => area("text-result").value || undefined);
  void showText();
}
