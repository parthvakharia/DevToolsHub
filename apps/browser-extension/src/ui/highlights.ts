import type { Language } from "../core/format.ts";

export type Style = "key" | "string" | "number" | "word" | "tag" | "match" | "even" | "odd" | "current";
export type Span = { style: Style; start: number; end: number };

// Colors text without adding elements for every piece of it.
const highlights = Object.fromEntries(
  (["key", "string", "number", "word", "tag", "match", "even", "odd", "current"] as const).map((style, priority) => {
    const highlight = new Highlight();
    highlight.priority = priority;
    CSS.highlights.set(style, highlight);
    return [style, highlight];
  }),
) as Record<Style, Highlight>;

/** Colors parts of a text node. Call the result to remove the colors. */
export function paint(node: Node, spans: Span[]): () => void {
  const length = node.nodeValue?.length ?? 0;
  const ranges = spans
    .filter(({ start, end }) => start < end && end <= length)
    .map(({ style, start, end }) => [style, new StaticRange({ startContainer: node, startOffset: start, endContainer: node, endOffset: end })] as const);
  for (const [style, range] of ranges) highlights[style].add(range);
  return () => {
    for (const [style, range] of ranges) highlights[style].delete(range);
  };
}

export function colors(line: string, language: Language): Span[] {
  const spans: Span[] = [];
  const add = (style: Style, start: number, text: string) => spans.push({ style, start, end: start + text.length });
  if (language === "json") {
    for (const match of line.matchAll(/("(?:[^"\\]|\\.)*"?)(\s*:)?|(-?\d[\d.eE+-]*)|\b(?:true|false|null)\b/g)) {
      add(match[1] ? (match[2] ? "key" : "string") : match[3] ? "number" : "word", match.index, match[1] ?? match[0]);
    }
    return spans;
  }
  for (const tag of line.matchAll(/<!--.*?(?:-->|$)|<[^>]*>?/g)) {
    if (tag[0].startsWith("<!--")) {
      add("word", tag.index, tag[0]);
      continue;
    }
    for (const part of tag[0].matchAll(/^<[/?!]?[^\s/>?]*|[/?]?>$|("[^"]*"?|'[^']*'?)|[^\s="'/>]+/g)) {
      add(part[1] ? "string" : part.index === 0 || part[0].endsWith(">") ? "tag" : "key", tag.index + part.index, part[0]);
    }
  }
  return spans;
}
