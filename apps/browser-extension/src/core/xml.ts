import { code, encode, errorAt, isSpace, Output, textStart } from "./bytes.ts";

const LESS = code("<"), GREATER = code(">"), SLASH = code("/"), QUOTE = code('"'), APOSTROPHE = code("'");
const AMPERSAND = code("&"), EQUALS = code("=");
const [COMMENT, COMMENT_END, CDATA, CDATA_END, PI_END, DOCTYPE] =
  ["<!--", "-->", "<![CDATA[", "]]>", "?>", "<!DOCTYPE"].map(encode) as [Uint8Array, Uint8Array, Uint8Array, Uint8Array, Uint8Array, Uint8Array];
const entities = ["amp", "lt", "gt", "quot", "apos"];

const fail = (reason: string, bytes: Uint8Array, offset: number): never => {
  throw errorAt("XML", reason, bytes, offset);
};
const has = (text: Uint8Array, bytes: Uint8Array, at: number): boolean => {
  for (let index = 0; index < text.length; index++) if (bytes[at + index] !== text[index]) return false;
  return true;
};
/** The position after some text, or -1. */
function endOf(text: Uint8Array, bytes: Uint8Array, from: number): number {
  for (let index = bytes.indexOf(text[0]!, from); index >= 0; index = bytes.indexOf(text[0]!, index + 1)) {
    if (has(text, bytes, index)) return index + text.length;
  }
  return -1;
}

const isNameStart = (byte: number | undefined): boolean =>
  byte !== undefined && (((byte | 0x20) >= 0x61 && (byte | 0x20) <= 0x7a) || byte === 0x5f || byte === 0x3a || byte >= 0x80);
const isName = (byte: number | undefined): boolean =>
  isNameStart(byte) || (byte !== undefined && ((byte >= 0x30 && byte <= 0x39) || byte === 0x2d || byte === 0x2e));
const isControl = (byte: number): boolean => byte < 0x20 && !isSpace(byte);
const isSame = (bytes: Uint8Array, first: number, second: number, length: number): boolean => {
  for (let index = 0; index < length; index++) if (bytes[first + index] !== bytes[second + index]) return false;
  return true;
};
const ascii = (bytes: Uint8Array, start: number, end: number): string => String.fromCharCode(...bytes.subarray(start, end));

/** A DOCTYPE can contain its own declarations inside [ ]. */
function endOfDoctype(bytes: Uint8Array, start: number): number {
  let quote = 0;
  let brackets = 0;
  for (let index = start; index < bytes.length; index++) {
    const byte = bytes[index]!;
    if (quote) {
      if (byte === quote) quote = 0;
    } else if (has(COMMENT, bytes, index)) {
      const end = endOf(COMMENT_END, bytes, index + 4);
      if (end < 0) return -1;
      index = end - 1;
    } else if (byte === QUOTE || byte === APOSTROPHE) quote = byte;
    else if (byte === code("[")) brackets++;
    else if (byte === code("]")) brackets--;
    else if (byte === GREATER && brackets <= 0) return index + 1;
  }
  return -1;
}

/** One flag for each element that has a closing tag, in order. */
class Flags {
  #values = new Uint8Array(1024);
  count = 0;
  add(): number {
    if (this.count === this.#values.length) {
      const larger = new Uint8Array(this.count * 2);
      larger.set(this.#values);
      this.#values = larger;
    }
    return this.count++;
  }
  set(index: number): void {
    this.#values[index] = 1;
  }
  has(index: number): boolean {
    return this.#values[index] === 1;
  }
}

type Open = { name: number; length: number; number: number; hasChildren: boolean; isFixed: boolean };

/**
 * Checks that XML is well formed, and finds which elements can be rearranged: those that contain
 * other things but no text. That isn't known until an element ends, so it happens before writing.
 */
export function checkXML(bytes: Uint8Array): Flags {
  const flags = new Flags();
  const open: Open[] = [];
  const begin = textStart(bytes);
  let index = begin;
  let hasRoot = false;
  let hasDoctype = false;

  /** Checks an & in text or in a value, and returns the position after it. */
  const checkEntity = (start: number): number => {
    let end = start + 1;
    while (isName(bytes[end]) || bytes[end] === code("#")) end++;
    const name = end - start < 64 ? ascii(bytes, start + 1, end) : "";
    if (bytes[end] !== code(";") || !name) fail("Write & as &amp;.", bytes, start);
    if (name.startsWith("#")) {
      const value = /^#x[\da-f]+$/i.test(name) ? parseInt(name.slice(2), 16) : /^#\d+$/.test(name) ? parseInt(name.slice(1), 10) : 0;
      const isAllowed = value === 9 || value === 10 || value === 13 || (value >= 0x20 && value < 0xd800) || (value >= 0xe000 && value <= 0x10ffff && value !== 0xfffe && value !== 0xffff);
      if (!isAllowed) fail(`&${name}; isn’t a valid character.`, bytes, start);
    } else if (!isNameStart(name.charCodeAt(0)) || (!hasDoctype && !entities.includes(name))) {
      fail(`&${name}; isn’t defined.`, bytes, start); // A DOCTYPE can define others.
    }
    return end + 1;
  };

  const checkOpeningTag = (start: number): void => {
    index++;
    const name = index;
    if (!isNameStart(bytes[index])) fail("Write < as &lt;, or put a tag name after it.", bytes, start);
    while (isName(bytes[index])) index++;
    const length = index - name;
    const attributes: [number, number][] = [];
    let isFixed = false;
    for (;;) {
      const before = index;
      while (index < bytes.length && isSpace(bytes[index]!)) index++;
      if (index >= bytes.length) fail("This tag isn’t closed.", bytes, start);
      const byte = bytes[index]!;
      const isEmpty = byte === SLASH && bytes[index + 1] === GREATER;
      if (byte === GREATER || isEmpty) {
        index += isEmpty ? 2 : 1;
        const parent = open[open.length - 1];
        if (parent) parent.hasChildren = true;
        else if (hasRoot) fail("There’s extra content after the end.", bytes, start);
        hasRoot = true;
        if (!isEmpty) open.push({ name, length, number: flags.add(), hasChildren: false, isFixed });
        return;
      }
      const attribute = index;
      if (!isNameStart(byte)) fail("This tag isn’t written correctly.", bytes, index);
      if (before === index) fail("A space is missing before this attribute.", bytes, index);
      while (isName(bytes[index])) index++;
      const size = index - attribute;
      if (attributes.some(([other, otherSize]) => otherSize === size && isSame(bytes, other, attribute, size))) {
        fail(`The attribute ${ascii(bytes, attribute, Math.min(index, attribute + 80))} is repeated.`, bytes, attribute);
      }
      attributes.push([attribute, size]);
      while (index < bytes.length && isSpace(bytes[index]!)) index++;
      if (bytes[index] !== EQUALS) fail("This attribute has no value.", bytes, attribute);
      index++;
      while (index < bytes.length && isSpace(bytes[index]!)) index++;
      const quote = bytes[index];
      if (quote !== QUOTE && quote !== APOSTROPHE) fail("Attribute values need quotes.", bytes, index);
      const value = ++index;
      while (index < bytes.length && bytes[index] !== quote) {
        const byte = bytes[index]!;
        if (byte === LESS) fail("Write < as &lt; in a value.", bytes, index);
        if (isControl(byte)) fail("This character isn’t allowed.", bytes, index);
        index = byte === AMPERSAND ? checkEntity(index) : index + 1;
      }
      if (index >= bytes.length) fail("This value has no closing quote.", bytes, value - 1);
      if (size === 9 && ascii(bytes, attribute, attribute + 9) === "xml:space" && index - value === 8 && ascii(bytes, value, index) === "preserve") isFixed = true;
      index++;
    }
  };

  while (index < bytes.length) {
    const start = index;
    const parent = open[open.length - 1];
    if (bytes[start] !== LESS) {
      let hasText = false;
      while (index < bytes.length && bytes[index] !== LESS) {
        const byte = bytes[index]!;
        if (!isSpace(byte)) {
          if (!parent) fail(hasRoot ? "There’s extra content after the end." : "XML starts with a < tag.", bytes, index);
          if (isControl(byte)) fail("This character isn’t allowed.", bytes, index);
          if (byte === CDATA_END[0] && has(CDATA_END, bytes, index)) fail("Write ]]> as ]]&gt;.", bytes, index);
          hasText = true;
        }
        index = byte === AMPERSAND ? checkEntity(index) : index + 1;
      }
      if (hasText && parent) parent.isFixed = true;
    } else if (bytes[start + 1] === SLASH) {
      const name = start + 2;
      index = name;
      while (isName(bytes[index])) index++;
      const length = index - name;
      while (index < bytes.length && isSpace(bytes[index]!)) index++;
      if (bytes[index] !== GREATER) fail("This closing tag isn’t written correctly.", bytes, start);
      index++;
      if (!parent) return fail("This closing tag has no opening tag.", bytes, start);
      if (parent.length !== length || !isSame(bytes, parent.name, name, length)) fail("A closing tag doesn’t match its opening tag.", bytes, start);
      open.pop();
      if (parent.hasChildren && !parent.isFixed) flags.set(parent.number);
    } else if (has(COMMENT, bytes, start)) {
      index = endOf(COMMENT_END, bytes, start + 4);
      if (index < 0) fail("This comment isn’t closed.", bytes, start);
      const dashes = endOf(encode("--"), bytes, start + 4);
      if (dashes < index - 1) fail("A comment can’t contain --.", bytes, dashes - 2);
      if (parent) parent.hasChildren = true;
    } else if (has(CDATA, bytes, start)) {
      if (!parent) return fail("CDATA has to be inside an element.", bytes, start);
      index = endOf(CDATA_END, bytes, start);
      if (index < 0) fail("This CDATA isn’t closed.", bytes, start);
      parent.isFixed = true;
    } else if (has(DOCTYPE, bytes, start)) {
      if (hasRoot || hasDoctype) fail("The DOCTYPE has to come before the first element.", bytes, start);
      hasDoctype = true;
      index = endOfDoctype(bytes, start);
      if (index < 0) fail("This DOCTYPE isn’t closed.", bytes, start);
    } else if (bytes[start + 1] === code("?")) {
      let nameEnd = start + 2;
      while (isName(bytes[nameEnd])) nameEnd++;
      if (nameEnd === start + 2 || !isNameStart(bytes[start + 2])) fail("This instruction has no name.", bytes, start);
      if (nameEnd === start + 5 && ascii(bytes, start + 2, nameEnd).toLowerCase() === "xml" && start !== begin) {
        fail("<?xml … ?> has to be at the very start.", bytes, start);
      }
      index = endOf(PI_END, bytes, nameEnd);
      if (index < 0) fail("This instruction isn’t closed.", bytes, start);
      if (parent) parent.hasChildren = true;
    } else checkOpeningTag(start);
  }
  if (open.length || !hasRoot) fail("The document ends too early.", bytes, index);
  return flags;
}

type Part = "open" | "close" | "empty" | "comment" | "text" | "other";

/** Changes only the space between tags. Elements that contain text are copied as they are. */
export function rewriteXML(bytes: Uint8Array, indentText: string | null): Uint8Array<ArrayBuffer> {
  const flags = checkXML(bytes);
  const indent = indentText === null ? null : encode(indentText);
  const output = new Output(indent ? bytes.length * 1.5 : bytes.length);
  let index = textStart(bytes);
  let depth = 0;
  let element = 0;

  /** Moves past the next tag, comment or piece of text. */
  const next = (): Part => {
    const start = index;
    if (bytes[start] !== LESS) {
      while (index < bytes.length && bytes[index] !== LESS) index++;
      return "text";
    }
    if (bytes[start + 1] === code("?")) {
      index = endOf(PI_END, bytes, start);
      return "other";
    }
    if (bytes[start + 1] === code("!")) {
      const isComment = has(COMMENT, bytes, start);
      index = isComment ? endOf(COMMENT_END, bytes, start + 4) : has(CDATA, bytes, start) ? endOf(CDATA_END, bytes, start) : endOfDoctype(bytes, start);
      return isComment ? "comment" : "other";
    }
    let quote = 0;
    for (;;) {
      const byte = bytes[index++]!;
      if (quote) {
        if (byte === quote) quote = 0;
      } else if (byte === GREATER) break;
      else if (byte === QUOTE || byte === APOSTROPHE) quote = byte;
    }
    return bytes[start + 1] === SLASH ? "close" : bytes[index - 2] === SLASH ? "empty" : "open";
  };
  const newLine = () => {
    if (indent && output.size) output.newLine(indent, depth);
  };
  /** Reduces the space inside a tag to single spaces. Quoted values are untouched. */
  const tidy = (start: number) => {
    let quote = 0;
    let hasSpace = false;
    for (let position = start; position < index; position++) {
      const byte = bytes[position]!;
      if (quote) {
        output.put(byte);
        if (byte === quote) quote = 0;
      } else if (isSpace(byte)) hasSpace = true;
      else {
        if (hasSpace && byte !== GREATER) output.put(0x20);
        hasSpace = false;
        if (byte === QUOTE || byte === APOSTROPHE) quote = byte;
        output.put(byte);
      }
    }
  };

  while (index < bytes.length) {
    const start = index;
    switch (next()) {
      case "text": // Only space gets here.
        break;
      case "open":
        newLine();
        if (flags.has(element++)) {
          tidy(start);
          depth++;
        } else {
          for (let level = 1; level > 0; ) {
            const part = next();
            if (part === "open") {
              level++;
              element++;
            } else if (part === "close") level--;
          }
          output.copy(bytes, start, index);
        }
        break;
      case "close":
        depth--;
        newLine();
        tidy(start);
        break;
      case "empty":
        newLine();
        tidy(start);
        break;
      case "comment":
        if (!indent) break; // Minifying removes these.
        newLine();
        output.copy(bytes, start, index);
        break;
      case "other":
        newLine();
        output.copy(bytes, start, index);
    }
  }
  if (indent) output.put(0x0a);
  return output.finish();
}
