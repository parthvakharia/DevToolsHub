import { parse } from "smol-toml";

const tokenPattern =
  /(?<space>[ \t]+)|(?<newline>\n)|(?<comment>#[^\n]*)|(?<string>"""(?:\\[\s\S]|(?!""")[\s\S])*"{3,5}|'''(?:(?!''')[\s\S])*'{3,5}|"(?:\\.|[^"\\\n])*"|'[^'\n]*')|(?<mark>[[\]{},=])|(?<bare>[^\s[\]{},=#"']+)/gy;

const parseExact = (text) => parse(text, { integersAsBigInt: true });

const fingerprint = (value) =>
  JSON.stringify(value, (_, item) =>
    typeof item === "bigint" ? `int:${item}` : typeof item === "number" ? `float:${item}` : item);

/** Tidies spacing and indentation. Comments, key order and line breaks in arrays stay. */
export function formatTOML(source, indent) {
  const text = source.replace(/\r\n/g, "\n");
  const before = parseExact(text);

  const lines = [[]];
  let position = 0;
  for (const match of text.matchAll(tokenPattern)) {
    if (match.index !== position) break;
    position += match[0].length;
    const kind = Object.keys(match.groups).find((name) => match.groups[name] !== undefined);
    if (kind === "newline") lines.push([]);
    else if (kind !== "space") lines.at(-1).push({ kind, text: match[0] });
  }
  if (position !== text.length) throw new Error("Couldn’t read this TOML.");

  const output = [];
  let depth = 0;
  for (const tokens of lines) {
    if (tokens.length === 0) {
      if (depth === 0 && output.length > 0 && output.at(-1) !== "") output.push("");
      continue;
    }
    const first = tokens[0].text;
    const previous = output.at(-1);
    if (depth === 0 && first === "[" && previous && !previous.startsWith("#")) output.push("");

    const closes = first === "]" || first === "}";
    let line = indent.repeat(Math.max(0, depth - (closes ? 1 : 0)));
    tokens.forEach((token, index) => {
      if (index > 0 && needsSpace(tokens[index - 1], token)) line += " ";
      line += token.kind === "comment" ? token.text.trimEnd() : token.text;
      if (token.kind === "mark" && "[{".includes(token.text)) depth += 1;
      if (token.kind === "mark" && "]}".includes(token.text)) depth -= 1;
    });
    output.push(line);
  }
  const result = output.join("\n").trimEnd() + "\n";

  // Never return text that means something different.
  if (fingerprint(parseExact(result)) !== fingerprint(before)) {
    throw new Error("Couldn’t format this TOML without changing its values.");
  }
  return result;
}

function needsSpace(left, right) {
  if (right.kind === "comment") return true;
  if (right.text === ",") return false;
  if (left.kind === "mark") {
    if (left.text === "[") return false;
    if (left.text === "{") return right.text !== "}";
    if (left.text === "]" && (right.text === "]" || right.text === "[")) return false;
  }
  if (right.kind === "mark") {
    if (right.text === "]") return false;
    return true;
  }
  // Dotted keys such as a."b".c
  if (left.kind === "bare" && left.text.endsWith(".")) return false;
  if (right.kind === "bare" && right.text.startsWith(".")) return false;
  return true;
}

export function tomlToJSON(source) {
  return parseExact(source.replace(/\r\n/g, "\n"));
}
