import { matchLimit, type RegexMatch, type RegexResult } from "../../core/regex.ts";
import { area, button, element, find, input, messageOf, setUpCopy, showMessage } from "../dom.ts";
import { paint } from "../highlights.ts";
import { Job } from "../jobs.ts";

const job = new Job("regex");
const text = area("regex-text");
const marks = find("regex-marks");
let removeMarks: (() => void) | undefined;
let timer = 0;

export async function showRegex(): Promise<void> {
  const pattern = input("regex-pattern").value;
  const replacement = input("regex-replaces").checked ? input("regex-replacement").value : undefined;
  input("regex-replacement").disabled = replacement === undefined;
  if (!pattern) {
    job.stop();
    show(undefined);
    return;
  }
  const flags = ["i", "m", "s", "u"].filter((flag) => input(`regex-${flag}`).checked).join("");
  try {
    const result = await job.run({ pattern, flags, text: text.value, replacement }, 3000, "This pattern took too long on this text, probably from nested repeats like (a+)+. Try making it more specific.");
    if (result) show(result);
  } catch (error) {
    show(undefined, messageOf(error));
  }
}

function show(result: RegexResult | undefined, message = ""): void {
  showMessage("regex-error", message);
  const matches = result?.matches ?? [];
  const count = matches.length;
  find("regex-count").textContent = !result ? "" : count ? `${result.isCut ? "First " : ""}${count.toLocaleString()} match${count === 1 ? "" : "es"}` : "No matches";
  find("regex-matches").replaceChildren(...matches.map(makeMatch));
  area("regex-result").value = result?.replaced ?? "";
  button("copy-regex").disabled = !result?.replaced;

  removeMarks?.();
  marks.textContent = `${text.value}\n`; // The extra line keeps the height the same as the field's.
  removeMarks = paint(marks.firstChild!, matches.map(({ start, value }, index) => ({ style: index % 2 ? "odd" : "even", start, end: start + value.length })));
  marks.scrollTop = text.scrollTop;
}

/** Long values are cut, because the whole text can be one match. */
const cut = (value: string): string => (value.length > 500 ? `${value.slice(0, 500)}…` : value);

function makeMatch({ start, value, groups }: RegexMatch, index: number): HTMLElement {
  const item = element("li");
  const end = start + value.length;
  const number = element("span", "muted", String(index + 1));
  number.title = `Characters ${start} to ${end}`;
  item.append(number, value ? cut(value) : element("span", "muted", "(empty)"));
  for (const group of groups) {
    const line = element("div");
    line.append(element("span", "muted", group.name), group.value === undefined ? element("span", "muted", "not matched") : cut(group.value));
    item.append(line);
  }
  return item;
}

export function setUpRegex(): void {
  input("regex-pattern").value = "(?<user>[\\w.+-]+)@(?<domain>[\\w-]+\\.[\\w.]+)";
  input("regex-replacement").value = "$<user> at $<domain>";
  text.value = "Write to support@example.com or sales@example.org.";
  find("regex").oninput = () => {
    // The old colors would be in the wrong places.
    if (marks.textContent !== `${text.value}\n`) removeMarks?.();
    clearTimeout(timer);
    timer = window.setTimeout(() => void showRegex(), text.value.length > 20_000 ? 200 : 0);
  };
  text.onscroll = () => (marks.scrollTop = text.scrollTop);
  setUpCopy(button("copy-regex"), () => area("regex-result").value || undefined);
  button("copy-regex").title = `Replaces every match, also after the first ${matchLimit.toLocaleString()}`;
  void showRegex();
}
