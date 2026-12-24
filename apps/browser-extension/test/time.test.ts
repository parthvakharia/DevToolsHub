import assert from "node:assert/strict";
import { test } from "node:test";
import { ToolError } from "../src/core/bytes.ts";
import { describeCron, nextRuns, parseCron } from "../src/core/cron.ts";
import { parseTime, relativeTime, timeRows } from "../src/core/timestamp.ts";

const at = (text: string): number => Date.parse(text);

test("reads Unix times by size", () => {
  for (const [text, unit] of [["1700000000", "seconds"], ["1700000000000", "milliseconds"], ["1700000000000000", "microseconds"], ["1700000000000000000", "nanoseconds"]] as const) {
    assert.deepEqual(parseTime(text, "UTC"), { time: at("2023-11-14T22:13:20Z"), unit });
  }
  assert.equal(parseTime("1700000000.5", "UTC")?.time, 1_700_000_000_500);
  assert.equal(parseTime("1700000000.001", "UTC")?.time, 1_700_000_000_001);
  assert.equal(parseTime("-86400", "UTC")?.time, -86_400_000);
  assert.equal(parseTime(" 0\n", "UTC")?.time, 0);
  assert.equal(parseTime("NOW", "UTC", 42)?.time, 42);
});

test("rejects what isn't a time", () => {
  for (const text of ["", "abc", "1-2", "12abc", "1.2.3", "--1", "99999999999999999999999999", "2024-13-45", "2024-02-30", "2024-01-01T25:00", "Tue, 14 Foo 2023 22:13:20 +0000", "0000-01-01"]) {
    assert.equal(parseTime(text, "UTC"), undefined, text);
  }
});

test("reads written dates", () => {
  const expected = at("2023-11-14T22:13:20Z");
  for (const text of ["2023-11-14T22:13:20Z", "2023-11-14T23:13:20+01:00", "2023-11-15 07:13:20", "Tue, 14 Nov 2023 22:13:20 +0000", "14 Nov 2023 17:13:20 EST", "Tue, 14 Nov 2023 22:13:20 GMT"]) {
    assert.equal(parseTime(text, "Asia/Tokyo")?.time, expected, text);
  }
  assert.equal(parseTime("2023-11-14T22:13:20.25Z", "UTC")?.time, expected + 250);
  assert.equal(parseTime("2024-01-01T15:30+05:30", "UTC")?.time, at("2024-01-01T10:00Z"));
  assert.equal(parseTime("2023-11-14", "America/New_York")?.time, at("2023-11-14T05:00Z"));
  // Clocks went forward at 2:00 and back at 2:00.
  assert.equal(parseTime("2024-03-10 03:00", "America/New_York")?.time, at("2024-03-10T07:00Z"));
  assert.equal(parseTime("2024-03-10 02:30", "America/New_York")?.time, at("2024-03-10T07:30Z"));
  assert.equal(parseTime("2024-11-03 01:30", "America/New_York")?.time, at("2024-11-03T05:30Z"));
});

test("shows times in a zone", () => {
  const time = at("2023-11-14T22:13:20Z");
  const rows = Object.fromEntries(timeRows(time, "Asia/Kolkata", time, "en-US"));
  assert.equal(rows["Unix seconds"], "1700000000");
  assert.equal(rows["ISO 8601"], "2023-11-15T03:43:20+05:30");
  assert.equal(rows["ISO 8601 UTC"], "2023-11-14T22:13:20.000Z");
  assert.equal(rows["RFC 2822"], "Wed, 15 Nov 2023 03:43:20 +0530");
  assert.equal(rows["Relative"], "now");
  assert.equal(Object.fromEntries(timeRows(-500, "UTC"))["Unix seconds"], "-1");
  assert.equal(Object.fromEntries(timeRows(time, "UTC"))["ISO 8601"], "2023-11-14T22:13:20Z");
  for (const text of ["0001-01-02T00:00:00Z", "9999-12-30T00:00:00Z"]) assert.equal(Object.fromEntries(timeRows(parseTime(text, "UTC")!.time, "UTC"))["ISO 8601"], text);
  assert.equal(relativeTime(3 * 3_600_000, 0, "en-US"), "in 3 hours");
  assert.equal(relativeTime(-2 * 86_400_000, 0, "en-US"), "2 days ago");
});

const runs = (text: string, after: string, count = 3, zone = "UTC") => nextRuns(parseCron(text), at(after), count, zone).map((time) => new Date(time).toISOString().slice(0, 16));

test("finds the next cron runs", () => {
  assert.deepEqual(runs("*/15 * * * *", "2024-01-01T00:07:30Z"), ["2024-01-01T00:15", "2024-01-01T00:30", "2024-01-01T00:45"]);
  assert.deepEqual(runs("*/15 * * * *", "2024-01-01T00:15:00Z", 1), ["2024-01-01T00:30"]);
  assert.deepEqual(runs("0 9 * * mon-fri", "2024-01-05T10:00:00Z", 2), ["2024-01-08T09:00", "2024-01-09T09:00"]);
  // The 13th, or any Friday.
  assert.deepEqual(runs("0 0 13 * 5", "2024-01-01T00:00:00Z"), ["2024-01-05T00:00", "2024-01-12T00:00", "2024-01-13T00:00"]);
  assert.deepEqual(runs("0 0 13 * *", "2024-01-01T00:00:00Z", 1), ["2024-01-13T00:00"]);
  // Odd days that are also Mondays.
  assert.deepEqual(runs("0 0 */2 * 1", "2023-12-31T00:00:00Z"), ["2024-01-01T00:00", "2024-01-15T00:00", "2024-01-29T00:00"]);
  for (const day of ["7", "0", "SUN"]) assert.deepEqual(runs(`0 0 * * ${day}`, "2024-01-01T00:00:00Z", 1), ["2024-01-07T00:00"]);
  assert.deepEqual(runs("@yearly", "2024-06-01T00:00:00Z", 1), ["2025-01-01T00:00"]);
  assert.deepEqual(runs("0 12 29 2 *", "2024-03-01T00:00:00Z", 1), ["2028-02-29T12:00"]);
  assert.deepEqual(runs("0 0 30 2 *", "2024-01-01T00:00:00Z"), []);
});

test("cron follows clock changes", () => {
  // 1:30 comes twice on November 3, and 2:30 not at all on March 10.
  assert.deepEqual(runs("30 1 * * *", "2024-11-02T12:00:00Z", 3, "America/New_York"), ["2024-11-03T05:30", "2024-11-04T06:30", "2024-11-05T06:30"]);
  assert.deepEqual(runs("30 2 * * *", "2024-03-09T12:00:00Z", 2, "America/New_York"), ["2024-03-11T06:30", "2024-03-12T06:30"]);
  // Midnight didn't exist in Beirut on March 31, 2024.
  assert.deepEqual(runs("30 1 31 3 *", "2024-03-01T00:00:00Z", 1, "Asia/Beirut"), ["2024-03-30T22:30"]);
});

test("reads cron fields", () => {
  const cron = parseCron("5,10-12,50-59/5 0-6/3 1 1 *");
  assert.deepEqual([cron.minute.values, cron.hour.values], [[5, 10, 11, 12, 50, 55], [0, 3, 6]]);
  assert.deepEqual(parseCron("5/20 * * * *").minute.values, [5, 25, 45]);
  assert.deepEqual(parseCron("* * * * */2").dayOfWeek.values, [0, 2, 4, 6]);
  for (const text of ["", "* * * *", "60 * * * *", "* 24 * * *", "* * 0 * *", "* * * 13 *", "* * * * 8", "*/0 * * * *", "5-1 * * * *", "a * * * *", "1,,2 * * * *", "1-2-3 * * * *", "1/2/3 * * * *", "* * * * * *", "@reboot"]) {
    assert.throws(() => parseCron(text), ToolError, text);
  }
});

test("explains cron in words", () => {
  const cases: Record<string, string> = {
    "* * * * *": "Every minute",
    "*/5 * * * *": "Every 5 minutes",
    "0 * * * *": "Every hour, on the hour",
    "30 9 * * 1-5": "At 09:30, Monday through Friday",
    "0 0 * * 0,6": "At 00:00, on weekends",
    "0 0 1 1 *": "At 00:00, on day 1 of the month, in January",
    "0 0 13 * 5": "At 00:00, on day 13 of the month or on Friday",
    "0 0 */2 * 1": "At 00:00, every 2 days of the month and on Monday",
    "0 9,17 * * *": "At 09:00 and 17:00",
    "*/10 9-17 * * *": "Every 10 minutes during hours 09:00–17:59",
    "0 */2 * * *": "Every 2 hours, on the hour",
    "15 */6 * * *": "Every 6 hours at minute 15",
  };
  for (const [text, words] of Object.entries(cases)) assert.equal(describeCron(parseCron(text)), words, text);
});
