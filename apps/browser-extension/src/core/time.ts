/** A date and time as shown on a clock somewhere. Months start at 1, and Sunday is weekday 0. */
export type Clock = { year: number; month: number; day: number; hour: number; minute: number; second: number; weekday: number };

const formatters = new Map<string, Intl.DateTimeFormat>();

export const localZone = (): string => Intl.DateTimeFormat().resolvedOptions().timeZone;

/** Milliseconds since 1970 for a UTC date, also for the years 1 to 99, which Date.UTC reads as 19xx. */
export function utc(year: number, month: number, day: number, hour = 0, minute = 0, second = 0, millisecond = 0): number {
  const date = new Date(0);
  date.setUTCFullYear(year, month - 1, day);
  return date.setUTCHours(hour, minute, second, millisecond);
}

export function clockAt(time: number, zone: string): Clock {
  let formatter = formatters.get(zone);
  if (!formatter) {
    formatter = new Intl.DateTimeFormat("en-US", { timeZone: zone, hourCycle: "h23", year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric", second: "numeric" });
    formatters.set(zone, formatter);
  }
  const found: Record<string, number> = {};
  for (const { type, value } of formatter.formatToParts(time)) found[type] = Number(value);
  const { year, month, day, hour, minute, second } = found as unknown as Clock;
  return { year, month, day, hour, minute, second, weekday: new Date(utc(year, month, day)).getUTCDay() };
}

/** How far ahead of UTC a zone is, in milliseconds. */
export function offsetAt(time: number, zone: string): number {
  const { year, month, day, hour, minute, second } = clockAt(time, zone);
  return utc(year, month, day, hour, minute, second) - Math.floor(time / 1000) * 1000;
}

/** The moment a clock in this zone shows a UTC-style time. Uses the first one if clocks go back then. */
export function fromClock(shown: number, zone: string): number {
  const day = 86_400_000;
  const before = shown - offsetAt(shown - day, zone);
  if (before + offsetAt(before, zone) === shown) return before;
  const after = shown - offsetAt(shown + day, zone);
  // When clocks skipped this time, reading it with the earlier offset gives the time just after.
  return after + offsetAt(after, zone) === shown ? after : before;
}
