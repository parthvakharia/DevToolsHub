import { decode, isSpace, textStart, ToolError } from "./bytes.ts";
import { rewriteJSON } from "./json.ts";
import { rewriteXML } from "./xml.ts";

export type Language = "json" | "xml";

export function detectLanguage(bytes: Uint8Array): Language {
  let index = textStart(bytes);
  while (index < bytes.length && isSpace(bytes[index]!)) index++;
  return bytes[index] === 0x3c ? "xml" : "json";
}

/** Formats with an indent, or minifies without one. */
export function format(bytes: Uint8Array, language: Language, indent: string | null): Uint8Array<ArrayBuffer> {
  try {
    return language === "json" ? rewriteJSON(bytes, indent) : rewriteXML(bytes, indent);
  } catch (error) {
    if (language === "xml" && error instanceof ToolError && /^\s*<(!doctype\s+html|html)\b/i.test(decode(bytes, textStart(bytes), 200))) {
      throw new ToolError("This is HTML. Only JSON and XML can be formatted here.");
    }
    throw error;
  }
}
