import { ToolError } from "./bytes.ts";
import { clockAt, fromClock, utc } from "./time.ts";

const monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

const shortcuts: Record<string, string> = {
  "@yearly": "0 0 1 1 *",
  "@annually": "0 0 1 1 *",
  "@monthly": "0 0 1 * *",
  "@weekly": "0 0 * * 0",
  "@daily": "0 0 * * *",
  "@midnight": "0 0 * * *",
  "@hourly": "0 * * * *",
};

type Field = {
  values: number[];
  /** True for * (or a step of one over the whole range), which matters for the words. */
  isWildcard: boolean;
  /** Starts with a star, even with a step after it. Vixie cron treats these as * when combining the two day fields. */
  startsWithStar: boolean;
};

/** A standard five-field cron schedule. For days of the week, 0 is Sunday, and 7 is read as Sunday. */
export type Cron = { minute: Field; hour: Field; dayOfMonth: Field; month: Field; dayOfWeek: Field };

export function parseCron(input: string): Cron {
  const text = shortcuts[input.trim().toLowerCase()] ?? input.trim();
  if (text.toLowerCase() === "@reboot") throw new ToolError("@reboot runs once when the computer starts, so it has no next run times.");
  const fields = text.split(/\s+/).filter(Boolean);
  if (fields.length === 6) throw new ToolError("This has 6 fields. Standard cron uses 5: minute, hour, day of month, month and day of week. Remove the seconds or year field.");
  if (fields.length !== 5) throw new ToolError("A cron expression needs 5 fields: minute, hour, day of month, month and day of week.");
  const dayOfWeek = parseField(fields[4]!, "day of week", 0, 7, dayNames);
  return {
    minute: parseField(fields[0]!, "minute", 0, 59),
    hour: parseField(fields[1]!, "hour", 0, 23),
    dayOfMonth: parseField(fields[2]!, "day of month", 1, 31),
    month: parseField(fields[3]!, "month", 1, 12, monthNames),
    dayOfWeek: { ...dayOfWeek, values: sorted(dayOfWeek.values.map((day) => day % 7)) },
  };
}

const sorted = (values: Iterable<number>): number[] => [...new Set(values)].sort((a, b) => a - b);

function parseField(text: string, name: string, first: number, last: number, names: string[] = []): Field {
  const example = names[0]?.slice(0, 3).toUpperCase();
  const invalid = new ToolError(`The ${name} field “${text}” isn’t valid. Use numbers ${first}–${last}${example ? ` or names like ${example}` : ""}, with * , - and /.`);
  const read = (token: string): number => {
    const index = names.findIndex((name) => name.slice(0, 3).toLowerCase() === token.toLowerCase());
    const value = /^\d+$/.test(token) ? Number(token) : index < 0 ? NaN : index + first;
    if (!(value >= first && value <= last)) throw invalid;
    return value;
  };
  // A step on the day of week runs over 0–6, so Sunday isn't counted twice.
  const end = last === 7 ? 6 : last;
  const values: number[] = [];
  let isWildcard = false;
  for (const part of text.split(",")) {
    const [base, stepText, ...extra] = part.split("/") as [string, string?, ...string[]];
    const step = stepText === undefined ? 1 : /^\d+$/.test(stepText) ? Number(stepText) : 0;
    if (!base || !step || extra.length) throw invalid;
    let lower = first;
    let upper = end;
    if (base === "*") isWildcard ||= step === 1;
    else if (base.includes("-")) {
      const ends = base.split("-");
      if (ends.length !== 2) throw invalid;
      [lower, upper] = [read(ends[0]!), read(ends[1]!)];
      if (lower > upper) throw new ToolError(`The ${name} range “${base}” goes backwards. Write the smaller value first.`);
    } else {
      lower = read(base);
      // "5/15" means from 5 to the end, every 15.
      upper = stepText === undefined ? lower : end;
    }
    for (let value = lower; value <= upper; value += step) values.push(value);
  }
  return { values: sorted(values), isWildcard, startsWithStar: text.startsWith("*") };
}

/** As in Vixie cron: when both day fields are restricted, a day matching either one counts. */
function dayMatches(cron: Cron, day: number, weekday: number): boolean {
  const inMonth = cron.dayOfMonth.values.includes(day);
  const inWeek = cron.dayOfWeek.values.includes(weekday);
  return cron.dayOfMonth.startsWithStar || cron.dayOfWeek.startsWithStar ? inMonth && inWeek : inMonth || inWeek;
}

/**
 * The next times it runs, after `after`. Skips whole days and hours that can't match, and gives up
 * after about eight years, so a schedule like February 30 returns no times instead of hanging.
 */
export function nextRuns(cron: Cron, after: number, count: number, zone: string): number[] {
  const minute = 60_000;
  const runs: number[] = [];
  let current = (Math.floor(after / minute) + 1) * minute;
  const limit = after + 8 * 366 * 86_400_000;
  // When clocks go back an hour, the same time comes twice. Cron runs it once.
  let lastShown = NaN;
  while (runs.length < count && current < limit) {
    const clock = clockAt(current, zone);
    if (!cron.month.values.includes(clock.month) || !dayMatches(cron, clock.day, clock.weekday)) {
      const tomorrow = fromClock(utc(clock.year, clock.month, clock.day + 1), zone);
      current = tomorrow > current ? tomorrow : current + 60 * minute;
    } else if (!cron.hour.values.includes(clock.hour)) current += (60 - clock.minute) * minute;
    else {
      const shown = utc(clock.year, clock.month, clock.day, clock.hour, clock.minute);
      if (cron.minute.values.includes(clock.minute)) {
        if (shown !== lastShown) runs.push(current);
        lastShown = shown;
      }
      current += minute;
    }
  }
  return runs;
}

// MARK: In words

const pad = (value: number): string => String(value).padStart(2, "0");
const isRun = (values: number[]): boolean => values.length > 2 && values.at(-1)! - values[0]! === values.length - 1;
const list = (items: string[]): string => (items.length < 2 ? items.join("") : `${items.slice(0, -1).join(", ")} and ${items.at(-1)}`);

/** Such as "At 09:30, Monday through Friday". */
export function describeCron(cron: Cron): string {
  const days = dayPhrase(cron);
  const months = cron.month.isWildcard ? "" : `, in ${list(cron.month.values.map((month) => monthNames[month - 1]!))}`;
  return timePhrase(cron) + (days && `, ${days}`) + months;
}

function timePhrase({ minute, hour }: Cron): string {
  const minutes = minute.values;
  const minuteStep = stepOf(minute.values, 0, 59);
  const atMinutes = () => list(minutes.map((value) => `minute ${value}`));
  if (minute.isWildcard) return hour.isWildcard ? "Every minute" : `Every minute during ${hourList(hour.values)}`;
  if (hour.isWildcard) {
    if (minuteStep) return minuteStep === 1 ? "Every minute" : `Every ${minuteStep} minutes`;
    return minutes.length === 1 && minutes[0] === 0 ? "Every hour, on the hour" : `Every hour at ${atMinutes()}`;
  }
  const hourStep = stepOf(hour.values, 0, 23);
  if (minutes.length === 1 && hourStep && hourStep > 1) return `Every ${hourStep} hours${minutes[0] ? ` at minute ${minutes[0]}` : ", on the hour"}`;
  if (minutes.length * hour.values.length <= 6) return `At ${list(hour.values.flatMap((hour) => minutes.map((minute) => `${pad(hour)}:${pad(minute)}`)))}`;
  const start = minuteStep ? (minuteStep === 1 ? "Every minute" : `Every ${minuteStep} minutes`) : `At ${atMinutes()}`;
  return `${start} during ${hourList(hour.values)}`;
}

function hourList(hours: number[]): string {
  const step = stepOf(hours, 0, 23);
  if (step && step > 1) return `every ${step} hours`;
  if (isRun(hours)) return `hours ${pad(hours[0]!)}:00–${pad(hours.at(-1)!)}:59`;
  return list(hours.map((hour) => `the ${pad(hour)}:00 hour`));
}

function dayPhrase({ dayOfMonth, dayOfWeek }: Cron): string {
  const week = dayOfWeek.values;
  const step = stepOf(dayOfMonth.values, 1, 31);
  const phrases: string[] = [];
  if (!dayOfMonth.isWildcard) phrases.push(step && step > 1 ? `every ${step} days of the month` : `on day ${list(dayOfMonth.values.map(String))} of the month`);
  if (!dayOfWeek.isWildcard) {
    if (week.join() === "0,6") phrases.push("on weekends");
    else if (isRun(week)) phrases.push(`${dayNames[week[0]!]} through ${dayNames[week.at(-1)!]}`);
    else phrases.push(`on ${list(week.map((day) => dayNames[day]!))}`);
  }
  return phrases.join(dayOfMonth.startsWithStar || dayOfWeek.startsWithStar ? " and " : " or ");
}

/** The step if the values are exactly every nth one across the whole range. */
function stepOf(values: number[], first: number, last: number): number | undefined {
  if (values.length < 2 || values[0] !== first) return undefined;
  const step = values[1]! - values[0]!;
  return values.length === Math.floor((last - first) / step) + 1 && values.every((value, index) => value === first + index * step) ? step : undefined;
}
