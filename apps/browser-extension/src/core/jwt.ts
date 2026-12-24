import { decodeBase64 } from "./base64.ts";
import { decode, ToolError } from "./bytes.ts";
import { rewriteJSON } from "./json.ts";

export type TimeStatus = "noExpiry" | "active" | "expired" | "notYetValid";

/** A decoded token. Decoding doesn't prove who made it. */
export type JWT = {
  header: string;
  payload: string;
  algorithm: string;
  expires: Date | undefined;
  notBefore: Date | undefined;
  issued: Date | undefined;
};

export function decodeJWT(token: string): JWT {
  const parts = token.trim().replace(/^bearer\s+/i, "").split(".");
  if (parts.length === 5) throw new ToolError("This token is encrypted (JWE), so it can’t be decoded here.");
  if (parts.length !== 3) throw new ToolError(`A JWT has three parts separated by dots. This has ${parts.length}.`);
  const header = readObject(parts[0]!, "header");
  const payload = readObject(parts[1]!, "payload");
  try {
    decodeBase64(parts[2]!);
  } catch {
    throw new ToolError("The signature isn’t valid Base64.");
  }
  const { alg } = header.values;
  const { exp, nbf, iat } = payload.values;
  return {
    header: header.text,
    payload: payload.text,
    algorithm: typeof alg === "string" ? alg : "missing",
    expires: date(exp),
    notBefore: date(nbf),
    issued: date(iat),
  };
}

export function timeStatus(jwt: JWT, now = new Date()): TimeStatus {
  if (jwt.expires && now >= jwt.expires) return "expired";
  if (jwt.notBefore && now < jwt.notBefore) return "notYetValid";
  return jwt.expires ? "active" : "noExpiry";
}

function readObject(part: string, name: string): { text: string; values: Record<string, unknown> } {
  let bytes: Uint8Array;
  try {
    bytes = decodeBase64(part);
  } catch {
    throw new ToolError(`The ${name} isn’t valid Base64.`);
  }
  try {
    // Shown as written, because reading large numbers into JavaScript would change them.
    const text = decode(rewriteJSON(bytes, "  "));
    if (text.startsWith("{")) return { text, values: JSON.parse(text) };
  } catch {}
  throw new ToolError(`The ${name} isn’t a JSON object.`);
}

function date(value: unknown): Date | undefined {
  if (typeof value !== "number") return undefined;
  const date = new Date(value * 1000);
  return Number.isNaN(date.getTime()) ? undefined : date;
}
