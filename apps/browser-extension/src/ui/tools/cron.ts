import { describeCron, nextRuns, parseCron } from "../../core/cron.ts";
import { localZone } from "../../core/time.ts";
import { relativeTime } from "../../core/timestamp.ts";
import { everySecond, find, input, messageOf, picker, showMessage, showRows } from "../dom.ts";

const examples = {
  "* * * * *": "Every minute",
  "*/5 * * * *": "Every 5 minutes",
  "0 * * * *": "Every hour",
  "0 0 * * *": "Every day at midnight",
  "0 9 * * 1-5": "Weekdays at 9:00",
  "30 3 * * 0": "Every Sunday at 3:30",
  "0 0 1 * *": "First of the month",
  "0 0 1 1,4,7,10 *": "Every quarter",
};
let runs: number[] = [];

export function showCron(): void {
  const text = input("cron-source").value;
  runs = [];
  let message = "";
  let words = "";
  try {
    const cron = parseCron(text);
    words = describeCron(cron);
    runs = nextRuns(cron, Date.now(), 10, localZone());
  } catch (error) {
    if (text.trim()) message = messageOf(error);
  }
  showMessage("cron-error", message);
  find("cron-result").hidden = !words;
  find("cron-words").textContent = words;
  find("cron-never").hidden = runs.length > 0;
  showRuns();
}

function showRuns(): void {
  const format = new Intl.DateTimeFormat(undefined, { weekday: "short", day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" });
  showRows("cron-rows", runs.map((time) => [format.format(time), relativeTime(time, Date.now())]), false);
}

export function setUpCron(): void {
  const chooser = picker("cron-examples");
  for (const [text, name] of Object.entries(examples)) chooser.add(new Option(name, text));
  input("cron-source").value = "*/15 9-17 * * 1-5";
  find("cron-zone").textContent = `In this computer’s time zone, ${localZone()}. Servers often use UTC.`;
  find("cron").oninput = () => {
    if (chooser.value) input("cron-source").value = chooser.value;
    chooser.value = "";
    showCron();
  };
  everySecond("cron", () => (runs[0] && runs[0] <= Date.now() ? showCron() : showRuns()));
  showCron();
}
