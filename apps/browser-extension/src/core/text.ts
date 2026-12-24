import { shuffled } from "./random.ts";

export const textCases = {
  camel: "camelCase",
  pascal: "PascalCase",
  snake: "snake_case",
  screamingSnake: "SCREAMING_SNAKE_CASE",
  kebab: "kebab-case",
  title: "Title Case",
  sentence: "Sentence case",
  lower: "lower case",
  upper: "UPPER CASE",
};
export type TextCase = keyof typeof textCases;

export type TextAction = "removeDuplicates" | "sort" | "reverse" | "removeEmpty" | "trim" | "shuffle" | "changeCase";
export type TextSplit = "auto" | "lines" | "commas" | "semicolons" | "tabs" | "pipes" | "spaces";

export type TextOptions = { action: TextAction; split?: TextSplit; ignoreCase?: boolean; descending?: boolean; textCase?: TextCase };
/** The new text, a summary such as "3 items, 1 duplicate removed", and what the text was split by. */
export type TextResult = { text: string; summary: string; splitBy: TextSplit };

type List = {
  items: string[];
  /** Put back between items, such as "\n", ", " or ",". */
  separator: string;
  splitBy: TextSplit;
  /** The line break at the end of the text, if any. It isn't an item, and stays at the end. */
  ending: string;
};

const delimiters: Partial<Record<TextSplit, string>> = { commas: ",", semicolons: ";", tabs: "\t", pipes: "|" };

export function changeText(text: string, options: TextOptions): TextResult {
  const { action, split = "auto", descending = false, textCase = "camel" } = options;
  if (action === "changeCase") return changeCase(text, textCase, split);
  // Sorting ignores case unless told otherwise; finding duplicates doesn't.
  const ignoreCase = options.ignoreCase ?? action === "sort";
  // Trimming a sentence, or removing empty items from it, shouldn't touch the spaces between its words.
  const list = splitText(text, split, action !== "trim" && action !== "removeEmpty");
  // The line break at the end would leave an empty line.
  if (action === "removeEmpty" && list.splitBy === "lines") list.ending = "";
  // "a , b" becomes "a, b". The space before | is usually wanted.
  if (action === "trim" && (list.splitBy === "commas" || list.splitBy === "semicolons")) list.separator = list.separator.replace(/^ /, "");

  const { items } = list;
  const result = changeItems(items, action, ignoreCase, descending);
  const output = join(list, result);
  const count = countOf(list, result.length);
  const removed = items.length - result.length;
  const isSame = result.every((item, index) => item === items[index]);
  const summaries = {
    removeDuplicates: removed ? `${count}, ${removed.toLocaleString()} duplicate${removed === 1 ? "" : "s"} removed` : `${count}, no duplicates`,
    removeEmpty: removed ? `${count}, ${removed.toLocaleString()} empty removed` : `${count}, none empty`,
    sort: isSame ? `${count}, already in order` : `${count} sorted`,
    reverse: `${count} reversed`,
    shuffle: `${count} shuffled`,
    trim: output === text ? `${count}, nothing to trim` : `${count} trimmed`,
  };
  return { text: output, summary: summaries[action], splitBy: list.splitBy };
}

function changeItems(items: string[], action: Exclude<TextAction, "changeCase">, ignoreCase: boolean, descending: boolean): string[] {
  switch (action) {
    case "sort": {
      const keys = items.map((item) => ({ item, key: naturalKey(ignoreCase ? item.toLowerCase() : item) }));
      return keys.sort((a, b) => compareNaturally(a.key, b.key) * (descending ? -1 : 1)).map(({ item }) => item);
    }
    case "removeDuplicates": {
      const seen = new Set<string>();
      return items.filter((item) => {
        const key = (ignoreCase ? item.toLowerCase() : item).normalize();
        return !seen.has(key) && seen.add(key);
      });
    }
    case "reverse":
      return items.toReversed();
    case "removeEmpty":
      return items.filter((item) => item.trim());
    case "trim":
      return items.map((item) => item.trim());
    case "shuffle":
      return shuffled(items);
  }
}

/** Natural order, so item2 comes before item10. */
const naturalKey = (text: string): string[] => text.match(/\d+|\D+/g) ?? [];

function compareNaturally(a: string[], b: string[]): number {
  for (let index = 0; index < Math.min(a.length, b.length); index++) {
    const [left, right] = [a[index]!, b[index]!];
    if (left === right) continue;
    if (/^\d/.test(left) && /^\d/.test(right)) {
      const [short, long] = [left.replace(/^0+/, ""), right.replace(/^0+/, "")];
      if (short.length !== long.length) return short.length - long.length;
      if (short !== long) return short < long ? -1 : 1;
    } else return left < right ? -1 : 1;
  }
  return a.length - b.length;
}

// MARK: Splitting

const join = (list: List, items: string[]): string => items.join(list.separator) + list.ending;

/** Such as "3 items", "1 line" or "5 words". */
function countOf(list: List, count: number): string {
  const noun = list.splitBy === "lines" ? "line" : list.splitBy === "spaces" ? "word" : "item";
  return `${count.toLocaleString()} ${noun}${count === 1 ? "" : "s"}`;
}

/** Splits text into lines and remembers how they ended, so Windows (CRLF) text stays CRLF. */
function linesOf(text: string): { lines: string[]; separator: string } {
  return { lines: text.split(/\r\n|\n|\r/), separator: text.includes("\r\n") ? "\r\n" : !text.includes("\n") && text.includes("\r") ? "\r" : "\n" };
}

function splitLines(text: string): List {
  const { lines, separator } = linesOf(text);
  const hasEnding = lines.length > 1 && !lines.at(-1);
  return { items: hasEnding ? lines.slice(0, -1) : lines, separator, splitBy: "lines", ending: hasEnding ? separator : "" };
}

/**
 * Auto uses lines when there are several. One line is split by the first of commas, semicolons,
 * tabs or | that it has, or else by spaces when `wordsAreItems`.
 */
function splitText(text: string, split: TextSplit, wordsAreItems: boolean): List {
  if (split === "lines") return splitLines(text);
  const { lines, separator } = linesOf(text);
  const ending = lines.length > 1 && !lines.at(-1) ? separator : "";
  if (split === "spaces") return splitWords(text, ending);
  if (split !== "auto") return splitItems(text, split, ending);
  // Several lines, not counting an empty one at the end.
  if (lines.length > 2 || (lines.length === 2 && lines[1])) return splitLines(text);
  const line = lines[0]!;
  for (const [found, delimiter] of Object.entries(delimiters)) if (line.includes(delimiter)) return splitItems(line, found as TextSplit, ending);
  return wordsAreItems && line.includes(" ") ? splitWords(line, ending) : splitLines(text);
}

function splitItems(text: string, splitBy: TextSplit, ending: string): List {
  const delimiter = delimiters[splitBy]!;
  const parts = text.split(delimiter);
  // Keeps the spacing used: "a, b" stays "a, b" and "a,b" stays "a,b".
  const hasSpacing = delimiter !== "\t" && parts.length > 1;
  const after = hasSpacing && parts.slice(1).every((part) => !part || part.startsWith(" "));
  const before = hasSpacing && parts.slice(0, -1).every((part) => !part || part.endsWith(" "));
  return { items: parts.map((part) => part.trim()), separator: (before ? " " : "") + delimiter + (after ? " " : ""), splitBy, ending };
}

const splitWords = (text: string, ending: string): List => ({ items: text.split(/\s+/).filter(Boolean), separator: " ", splitBy: "spaces", ending });

// MARK: Case

const identifierStyles: TextCase[] = ["camel", "pascal", "snake", "screamingSnake", "kebab"];

/**
 * Converts each line on its own, so a list of names stays a list. For identifier styles such as
 * snake_case, one line with commas, semicolons, tabs or | is a list too.
 */
function changeCase(text: string, textCase: TextCase, split: TextSplit): TextResult {
  // Auto: lists only for identifier styles, so "hello, world" in Sentence case stays one sentence.
  const list = split === "auto" && !identifierStyles.includes(textCase) ? splitLines(text) : splitText(text, split, false);
  const output = join(list, list.items.map((item) => convert(item, textCase)));
  const summary = output === text ? `Already ${textCases[textCase]}` : `${countOf(list, list.items.length)} converted to ${textCases[textCase]}`;
  return { text: output, summary, splitBy: list.splitBy };
}

const capitalized = (word: string): string => word.replace(/^./u, (first) => first.toUpperCase()).replace(/(?<=^.).*/su, (rest) => rest.toLowerCase());

function convert(line: string, textCase: TextCase): string {
  if (textCase === "lower") return line.toLowerCase();
  if (textCase === "upper") return line.toUpperCase();
  if (textCase === "sentence") return line.toLowerCase().replace(/^\s*\p{L}/u, (start) => start.toUpperCase());
  const words = wordsOf(line);
  if (!words.length) return line;
  const lower = words.map((word) => word.toLowerCase());
  switch (textCase) {
    case "camel":
      return lower[0]! + words.slice(1).map(capitalized).join("");
    case "pascal":
      return words.map(capitalized).join("");
    case "title":
      return words.map(capitalized).join(" ");
    case "snake":
      return lower.join("_");
    case "screamingSnake":
      return lower.join("_").toUpperCase();
    case "kebab":
      return lower.join("-");
  }
}

/** Splits "parseHTTPResponse_v2 value" into parse, HTTP, Response, v2, value. */
export function wordsOf(text: string): string[] {
  // Breaks between a lowercase letter or digit and a capital, and before the last capital of an
  // acronym: the R in "HTTPResponse" starts "Response".
  return (text.match(/[\p{L}\p{N}\p{M}]+/gu) ?? []).flatMap((word) => word.split(/(?<=[\p{Ll}\p{N}]\p{M}*)(?=\p{Lu})|(?<=\p{Lu}\p{M}*)(?=\p{Lu}\p{M}*\p{Ll})/u));
}

// MARK: Counting

export type TextStats = { characters: number; words: number; lines: number; bytes: number };

export function countText(text: string): TextStats {
  let characters = 0;
  let words = 0;
  // Simple text has one character per code unit, except in Windows line endings.
  if (/^[\0-\x7f]*$/.test(text)) characters = text.length - (text.match(/\r\n/g)?.length ?? 0);
  else for (const _ of new Intl.Segmenter().segment(text)) characters++;
  for (const { isWordLike } of new Intl.Segmenter(undefined, { granularity: "word" }).segment(text)) if (isWordLike) words++;
  return { characters, words, lines: text ? linesOf(text).lines.length : 0, bytes: new TextEncoder().encode(text).length };
}
