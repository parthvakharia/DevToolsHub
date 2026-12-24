import { clockAt, fromClock, offsetAt, utc } from "./time.ts";

export type UnixUnit = "seconds" | "milliseconds" | "microseconds" | "nanoseconds";
/** The unit is set when the input was a Unix number. */
export type ParsedTime = { time: number; unit?: UnixUnit };

const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
/** Hours from UTC for the zone names that old email headers use. */
const zoneNames: Record<string, number> = { Z: 0, UT: 0, UTC: 0, GMT: 0, EST: -5, EDT: -4, CST: -6, CDT: -5, MST: -7, MDT: -6, PST: -8, PDT: -7 };

/**
 * Accepts Unix time in seconds, milliseconds, microseconds or nanoseconds (picked by size),
 * ISO 8601 with or without a time zone, RFC 2822 as in email headers, and "now".
 */
export function parseTime(input: string, zone: string, now = Date.now()): ParsedTime | undefined {
  const text = input.trim();
  if (text.toLowerCase() === "now") return { time: now };
  if (/^-?\d+(\.\d+)?$/.test(text)) return parseUnix(text);
  const time = parseISO(text, zone) ?? parseRFC2822(text);
  return time === undefined ? undefined : { time };
}

function parseUnix(text: string): ParsedTime | undefined {
  // By the number of whole digits: 10 for seconds today, 13 for milliseconds and so on.
  const digits = text.replace("-", "").split(".")[0]!.length;
  const [unit, perMillisecond]: [UnixUnit, number] = digits <= 11 ? ["seconds", 0.001] : digits <= 14 ? ["milliseconds", 1] : digits <= 17 ? ["microseconds", 1e3] : ["nanoseconds", 1e6];
  const time = Math.floor(unit === "seconds" ? Number((Number(text) * 1000).toFixed(3)) : Number(text) / perMillisecond);
  // Year 1 to 9999, so formatting never fails.
  return time > -62_135_596_800_000 && time < 253_402_300_800_000 ? { time, unit } : undefined;
}

function checkedUTC(year: number, month: number, day: number, hour: number, minute: number, second: number, millisecond = 0): number | undefined {
  const time = utc(year, month, day, hour, minute, second, millisecond);
  // Dates like February 30 would move into the next month.
  const isReal = new Date(time).getUTCDate() === day && month >= 1 && month <= 12 && hour < 24 && minute < 60 && second < 60;
  return isReal && year > 0 ? time : undefined;
}

function parseISO(text: string, zone: string): number | undefined {
  const match = text.match(/^(\d{4})-(\d\d)-(\d\d)(?:[T ](\d\d):(\d\d)(?::(\d\d)(?:\.(\d+))?)?(?:(Z)|([+-])(\d\d):?(\d\d))?)?$/i);
  if (!match) return undefined;
  const [year, month, day, hour = 0, minute = 0, second = 0] = match.slice(1, 7).map((part) => Number(part ?? 0));
  const time = checkedUTC(year!, month!, day!, hour, minute, second, Number((match[7] ?? "0").padEnd(3, "0").slice(0, 3)));
  if (time === undefined) return undefined;
  if (match[8]) return time;
  if (match[9]) return time - offsetOf(match[9], match[10]!, match[11]!);
  return fromClock(time, zone);
}

const offsetOf = (sign: string, hours: string, minutes: string): number => (sign === "-" ? -1 : 1) * (Number(hours) * 60 + Number(minutes)) * 60_000;

function parseRFC2822(text: string): number | undefined {
  const match = text.match(/^(?:[a-z]{3}, *)?(\d{1,2}) ([a-z]{3}) (\d{4}) (\d\d):(\d\d)(?::(\d\d))? (?:([+-])(\d\d)(\d\d)|([a-z]{1,3}))$/i);
  if (!match) return undefined;
  const month = months.findIndex((name) => name.toLowerCase() === match[2]!.toLowerCase()) + 1;
  const time = checkedUTC(Number(match[3]), month, Number(match[1]), Number(match[4]), Number(match[5]), Number(match[6] ?? 0));
  if (time === undefined) return undefined;
  if (match[7]) return time - offsetOf(match[7], match[8]!, match[9]!);
  const hours = zoneNames[match[10]!.toUpperCase()];
  return hours === undefined ? undefined : time - hours * 3_600_000;
}

const pad = (value: number, length = 2): string => String(value).padStart(length, "0");

/** The time in every format, shown in `zone`. */
export function timeRows(time: number, zone: string, now = Date.now(), locale?: string): [label: string, value: string][] {
  const { year, month, day, hour, minute, second, weekday } = clockAt(time, zone);
  const offset = offsetAt(time, zone);
  const size = Math.abs(offset) / 1000;
  const sign = offset < 0 ? "-" : "+";
  const [hours, minutes, seconds] = [pad(Math.floor(size / 3600)), pad(Math.floor(size / 60) % 60), size % 60];
  const clock = `${pad(hour)}:${pad(minute)}:${pad(second)}`;
  // Before time zones were agreed on, offsets had seconds too.
  const isoOffset = offset ? `${sign}${hours}:${minutes}${seconds ? `:${pad(seconds)}` : ""}` : "Z";
  return [
    ["Unix seconds", String(Math.floor(time / 1000))],
    ["Unix milliseconds", String(time)],
    ["ISO 8601", `${pad(year, 4)}-${pad(month)}-${pad(day)}T${clock}${isoOffset}`],
    ["ISO 8601 UTC", new Date(time).toISOString()],
    ["RFC 2822", `${days[weekday]}, ${pad(day)} ${months[month - 1]} ${pad(year, 4)} ${clock} ${sign}${hours}${minutes}`],
    ["Readable", new Intl.DateTimeFormat(locale, { timeZone: zone, dateStyle: "full", timeStyle: "long" }).format(time)],
    ["Relative", relativeTime(time, now, locale)],
  ];
}

const units: [Intl.RelativeTimeFormatUnit, number][] = [["year", 31_557_600], ["month", 2_629_800], ["week", 604_800], ["day", 86_400], ["hour", 3600], ["minute", 60], ["second", 1]];

/** Such as "in 3 hours" or "2 days ago". */
export function relativeTime(time: number, now: number, locale?: string): string {
  const seconds = Math.trunc((time - now) / 1000);
  if (!seconds) return "now";
  const [unit, size] = units.find(([, size]) => Math.abs(seconds) >= size)!;
  return new Intl.RelativeTimeFormat(locale).format(Math.trunc(seconds / size), unit);
}
