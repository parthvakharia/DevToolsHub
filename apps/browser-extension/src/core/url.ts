import { ToolError } from "./bytes.ts";

/**
 * component: for one value, such as a query parameter. Encodes / ? & = and so on.
 * whole: for a whole URL. Keeps / ? & = and existing % escapes.
 * form: HTML form style, where spaces become +.
 */
export type URLMode = "component" | "whole" | "form";

export function encodeURL(text: string, mode: URLMode): string {
  const source = text.toWellFormed(); // Half of an emoji can't be encoded.
  if (mode === "component") return encodeURIComponent(source);
  if (mode === "whole") {
    // Escapes that are already there stay as they are; any other % becomes %25.
    return source.replace(/%(?![0-9a-f]{2})|[^%a-z0-9\-_.!~*'();,/?:@&=+$#[\]]+/gi, encodeURIComponent);
  }
  return encodeURIComponent(source)
    .replace(/[!~*'()]/g, (character) => `%${character.charCodeAt(0).toString(16).toUpperCase()}`)
    .replaceAll("%20", "+");
}

export function decodeURL(text: string, mode: URLMode): string {
  try {
    return decodeURIComponent(mode === "form" ? text.replaceAll("+", " ") : text);
  } catch {
    throw new ToolError("This has a % that isn’t followed by two hex digits, or the bytes aren’t valid UTF-8.");
  }
}

export type URLParts = {
  parts: [name: string, value: string][];
  /** Decoded. The value is undefined when the item has no = at all. */
  query: [name: string, value: string | undefined][];
};

/** The parts of a URL, decoded and otherwise as written. Undefined if it isn't a URL with a scheme. */
export function splitURL(text: string): URLParts | undefined {
  const match = text.trim().match(/^([a-z][a-z0-9+.-]*):(?:\/\/([^/?#]*))?([^?#]*)(?:\?([^#]*))?(?:#(.*))?$/is);
  if (!match) return undefined;
  const [, scheme, authority = "", path, query = "", fragment] = match;
  const [, user, password, host, port] = authority.match(/^(?:([^:]*?)(?::(.*))?@)?(\[[^\]]*\]|[^:]*)(?::(\d*))?$/s) ?? [];
  const parts: URLParts["parts"] = [["Scheme", scheme!]];
  if (user !== undefined) parts.push(["User", decodePart(user)]);
  if (password !== undefined) parts.push(["Password", "••••••"]);
  if (host) parts.push(["Host", decodePart(host)]);
  if (port) parts.push(["Port", port]);
  if (path) parts.push(["Path", decodePart(path)]);
  if (fragment !== undefined) parts.push(["Fragment", decodePart(fragment)]);
  return {
    parts,
    query: query.split("&").filter(Boolean).map((pair) => {
      const equals = pair.indexOf("=");
      const decode = (piece: string) => decodePart(piece.replaceAll("+", " "), piece);
      return equals < 0 ? [decode(pair), undefined] : [decode(pair.slice(0, equals)), decode(pair.slice(equals + 1))];
    }),
  };
}

function decodePart(text: string, original = text): string {
  try {
    return decodeURIComponent(text);
  } catch {
    return original;
  }
}
