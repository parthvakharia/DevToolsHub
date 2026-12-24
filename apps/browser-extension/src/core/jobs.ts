import { compareText, diffItems, type DiffOptions } from "./diff.ts";
import { hashAll } from "./hash.ts";
import { testRegex } from "./regex.ts";
import { changeText, countText, type TextOptions } from "./text.ts";

/** Work that can take a while, so it runs in a worker. */
export const jobs = {
  diff({ left, right, options, context, inline }: { left: string; right: string; options: DiffOptions; context: number | undefined; inline: boolean }) {
    const { rows, removed, added } = compareText(left, right, options);
    return { items: diffItems(rows, { context, inline }), removed, added };
  },
  regex: ({ pattern, flags, text, replacement }: { pattern: string; flags: string; text: string; replacement: string | undefined }) => testRegex(pattern, flags, text, replacement),
  text: ({ text, options }: { text: string; options: TextOptions }) => ({ result: changeText(text, options), stats: countText(text) }),
  hash: async ({ data, key }: { data: Blob; key: Uint8Array<ArrayBuffer> | undefined }) => hashAll(new Uint8Array(await data.arrayBuffer()), key),
};

export type Jobs = typeof jobs;
export type JobRequest = { [Kind in keyof Jobs]: { kind: Kind; input: Parameters<Jobs[Kind]>[0] } }[keyof Jobs];
export type JobResponse = { output: unknown } | { error: string };
