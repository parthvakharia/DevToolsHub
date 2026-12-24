import type { Tool } from "../tools.ts";
import { find } from "./dom.ts";
import { getDecoding, setDecoding } from "./decoders.ts";
import { getHashFile, setHashFile } from "./tools/hash.ts";
import { updates } from "./tools/index.ts";

/** What's in every tool except the formatter, so it can move between the panel and a tab. */
export type Fields = { values: Record<string, string | boolean>; isDecoding: boolean; hashFile: File | undefined };

type Field = HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement;
const allFields = (): Field[] => [...document.querySelectorAll<Field>("main:not(#formatter) :is(input:not([type=file]), textarea, select)")];
const hasCheck = (field: Field): field is HTMLInputElement => field.type === "checkbox" || field.type === "radio";

export function getFields(): Fields {
  const values = Object.fromEntries(allFields().map((field) => [field.id, hasCheck(field) ? field.checked : field.value]));
  return { values, isDecoding: getDecoding(), hashFile: getHashFile() };
}

export function setFields({ values, isDecoding, hashFile }: Fields): void {
  for (const field of allFields()) {
    const value = values[field.id];
    if (hasCheck(field)) field.checked = value === true;
    else if (typeof value === "string") field.value = value;
  }
  setDecoding(isDecoding);
  setHashFile(hashFile);
  for (const tool of Object.keys(updates) as Tool[]) updates[tool]!();
}

/** Puts text from a page into a tool. */
export function setText(tool: Tool, id: string, text: string): void {
  find<HTMLTextAreaElement>(id).value = text;
  updates[tool]?.();
}
