import { ToolError } from "./bytes.ts";

export type RegexGroup = { name: string; value: string | undefined };
export type RegexMatch = { start: number; value: string; groups: RegexGroup[] };
export type RegexResult = {
  matches: RegexMatch[];
  /** True when there were more matches than the limit. */
  isCut: boolean;
  /** The text with every match replaced, when there's a replacement. */
  replaced: string | undefined;
};

export const matchLimit = 1000;

/** Uses JavaScript's own regular expressions. Can take practically forever, so run it in a worker. */
export function testRegex(pattern: string, flags: string, text: string, replacement?: string, limit = matchLimit): RegexResult {
  let regex: RegExp;
  try {
    regex = new RegExp(pattern, `g${flags}`);
  } catch (error) {
    const reason = (error as Error).message.split(": ").at(-1)!;
    throw new ToolError(`This pattern isn’t valid: ${reason[0]!.toLowerCase()}${reason.slice(1)}.`);
  }
  const names = groupNames(pattern);
  const result: RegexResult = { matches: [], isCut: false, replaced: undefined };
  let replaced = "";
  let copiedUpTo = 0;
  for (const match of text.matchAll(regex)) {
    if (replacement !== undefined) {
      replaced += text.slice(copiedUpTo, match.index) + expand(replacement, match);
      copiedUpTo = match.index + match[0].length;
    }
    if (result.matches.length === limit) {
      result.isCut = true;
      if (replacement === undefined) break;
      continue;
    }
    result.matches.push({ start: match.index, value: match[0], groups: match.slice(1).map((value, index) => ({ name: names[index] ?? `$${index + 1}`, value })) });
  }
  if (replacement !== undefined) result.replaced = replaced + text.slice(copiedUpTo);
  return result;
}

/** The name of each group in a valid pattern, or undefined for those with only a number. */
function groupNames(pattern: string): (string | undefined)[] {
  const names: (string | undefined)[] = [];
  let isInClass = false;
  for (const [token, name] of pattern.matchAll(/\\.|[[\]]|\((?!\?)|\(\?<(?![=!])([^>]*)>/gsu)) {
    if (token === "[") isInClass = true;
    else if (token === "]") isInClass = false;
    else if (token[0] === "(" && !isInClass) names.push(name);
  }
  return names;
}

/** Like JavaScript's own ($1, $&, $<name>, $$), and also $0 and ${name} as in the Mac app. */
function expand(template: string, match: RegExpExecArray): string {
  return template.replace(/\$(?:(\$)|([&0])|([1-9]\d?)|<([^>]*)>|\{([^}]*)\})/g, (token, dollar, whole, number, name, braced) => {
    if (dollar) return "$";
    if (whole) return match[0];
    if (number) {
      if (Number(number) < match.length) return match[Number(number)] ?? "";
      // With fewer than ten groups, $10 is group 1 and then a 0.
      return number.length === 2 && Number(number[0]) < match.length ? (match[Number(number[0])] ?? "") + number[1] : token;
    }
    const key = name ?? braced;
    return match.groups && key in match.groups ? (match.groups[key] ?? "") : token;
  });
}
