import { ToolError } from "./bytes.ts";

/** URL-safe output uses - and _ and has no padding, as in JWTs. */
export function encodeBase64(bytes: Uint8Array, urlSafe = false): string {
  let binary = "";
  for (let start = 0; start < bytes.length; start += 0x8000) binary += String.fromCharCode(...bytes.subarray(start, start + 0x8000));
  const text = btoa(binary);
  return urlSafe ? text.replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "") : text;
}

/** Accepts both alphabets, missing padding, line breaks and data: URLs. */
export function decodeBase64(text: string): Uint8Array<ArrayBuffer> {
  let body = text.trim();
  if (/^data:/i.test(body)) {
    const comma = body.indexOf(",");
    if (comma < 0 || !/;base64$/i.test(body.slice(0, comma))) throw new ToolError("This data: URL isn’t Base64.");
    body = body.slice(comma + 1);
  }
  body = body.replace(/[ \t\r\n]+/g, "");
  const wrong = body.match(/[^A-Za-z0-9+/_=-]/u);
  if (wrong) throw new ToolError(`“${wrong[0]}” isn’t a Base64 character.`);
  const padding = body.match(/=*$/)![0].length;
  body = body.slice(0, body.length - padding);
  if (body.includes("=")) throw new ToolError("There is text after the = padding.");
  const needed = (4 - (body.length % 4)) % 4;
  if (needed === 3 || (padding > 0 && padding !== needed)) throw new ToolError("The Base64 text is incomplete.");
  const binary = atob(body.replaceAll("-", "+").replaceAll("_", "/"));
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index++) bytes[index] = binary.charCodeAt(index);
  return bytes;
}

/** The text in some bytes, or undefined if they aren't text. */
export function textIn(bytes: Uint8Array): string | undefined {
  try {
    const text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    return /[\0-\x08\x0e-\x1a\x1c-\x1f]/.test(text) ? undefined : text;
  } catch {
    return undefined;
  }
}
