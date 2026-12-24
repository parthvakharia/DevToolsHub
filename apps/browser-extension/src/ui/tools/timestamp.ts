import { localZone } from "../../core/time.ts";
import { parseTime, timeRows, type ParsedTime } from "../../core/timestamp.ts";
import { button, everySecond, find, input, picker, showMessage, showRows } from "../dom.ts";

const commonZones = ["UTC", "America/Los_Angeles", "America/New_York", "Europe/London", "Europe/Berlin", "Asia/Kolkata", "Asia/Singapore", "Asia/Tokyo", "Australia/Sydney"];
const source = input("timestamp-source");
let parsed: ParsedTime | undefined;

const zone = (): string => picker("timestamp-zone").value || localZone();

export function showTimestamp(): void {
  parsed = parseTime(source.value, zone());
  showMessage("timestamp-error", parsed || !source.value.trim() ? "" : "Enter Unix time in seconds or milliseconds, or a date like 2025-01-31T09:30:00Z.");
  showMessage("timestamp-unit", parsed?.unit && `Read as Unix time in ${parsed.unit}.`);
  for (const move of find("timestamp-move").querySelectorAll("button")) move.disabled = !parsed;
  showTimes();
}

const showTimes = (): void => showRows("timestamp-rows", parsed ? timeRows(parsed.time, zone()) : []);

function setTime(time: number): void {
  source.value = String(parsed?.unit === "milliseconds" ? time : Math.floor(time / 1000));
  showTimestamp();
}

export function setUpTimestamp(): void {
  const zones = picker("timestamp-zone");
  zones.add(new Option(`This computer (${localZone()})`, ""));
  for (const name of new Set([...commonZones, ...Intl.supportedValuesOf("timeZone")])) zones.add(new Option(name, name));
  zones.value = localStorage.getItem("zone") ?? "";
  if (zones.selectedIndex < 0) zones.value = "";
  zones.onchange = () => localStorage.setItem("zone", zones.value);

  find("timestamp").oninput = showTimestamp;
  button("timestamp-now").onclick = () => setTime(Date.now());
  for (const move of find("timestamp-move").querySelectorAll("button")) move.onclick = () => parsed && setTime(parsed.time + Number(move.dataset.seconds) * 1000);
  everySecond("timestamp", showTimes); // Keeps the relative time right.
  setTime(Date.now());
}
