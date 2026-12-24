import { code, encode, errorAt, isSpace, Output, textStart } from "./bytes.ts";

const depthLimit = 512;
const QUOTE = code('"'), BACKSLASH = code("\\"), COMMA = code(","), COLON = code(":");
const OPEN_OBJECT = code("{"), CLOSE_OBJECT = code("}"), OPEN_ARRAY = code("["), CLOSE_ARRAY = code("]");

const isDigit = (byte: number | undefined): boolean => byte !== undefined && byte >= 0x30 && byte <= 0x39;
const isHexDigit = (byte: number | undefined): boolean =>
  isDigit(byte) || (byte !== undefined && (byte & 0xdf) >= 0x41 && (byte & 0xdf) <= 0x46);
const fail = (reason: string, bytes: Uint8Array, offset: number): never => {
  throw errorAt("JSON", reason, bytes, offset);
};

type Expected = "value" | "valueOrEnd" | "key" | "keyOrEnd" | "colon" | "commaOrEnd" | "nothing";

/** Checks JSON against the standard (RFC 8259) without building any objects. */
export function checkJSON(bytes: Uint8Array): void {
  let index = textStart(bytes);
  let expected: Expected = "value";
  const isObject: boolean[] = []; // One entry for each open { or [.
  const close = () => {
    isObject.pop();
    expected = isObject.length ? "commaOrEnd" : "nothing";
    index++;
  };

  while (index < bytes.length) {
    const byte = bytes[index]!;
    if (isSpace(byte)) {
      index++;
      continue;
    }
    switch (expected) {
      case "value":
      case "valueOrEnd":
        if (byte === CLOSE_ARRAY) {
          if (expected === "value") fail(isObject.at(-1) === false ? "Remove the comma before ]." : "A value should be here.", bytes, index);
          close();
        } else if (byte === OPEN_OBJECT || byte === OPEN_ARRAY) {
          if (isObject.length >= depthLimit) fail(`It’s nested more than ${depthLimit} levels deep.`, bytes, index);
          isObject.push(byte === OPEN_OBJECT);
          expected = byte === OPEN_OBJECT ? "keyOrEnd" : "valueOrEnd";
          index++;
        } else {
          index = checkSimpleValue(bytes, index);
          expected = isObject.length ? "commaOrEnd" : "nothing";
        }
        break;
      case "key":
      case "keyOrEnd":
        if (byte === CLOSE_OBJECT) {
          if (expected === "key") fail("Remove the comma before }.", bytes, index);
          close();
        } else {
          if (byte !== QUOTE) fail("A key in double quotes should be here.", bytes, index);
          index = checkString(bytes, index);
          expected = "colon";
        }
        break;
      case "colon":
        if (byte !== COLON) fail("A : is missing after the key.", bytes, index);
        expected = "value";
        index++;
        break;
      case "commaOrEnd": {
        const inObject = isObject[isObject.length - 1]!;
        if (byte === COMMA) {
          expected = inObject ? "key" : "value";
          index++;
        } else if (byte === (inObject ? CLOSE_OBJECT : CLOSE_ARRAY)) close();
        else fail(`A comma or ${inObject ? "}" : "]"} should be here.`, bytes, index);
        break;
      }
      case "nothing":
        fail("There’s extra text after the end.", bytes, index);
    }
  }
  if (expected !== "nothing") fail("It ends too early.", bytes, index);
}

function checkString(bytes: Uint8Array, start: number): number {
  let index = start + 1;
  while (index < bytes.length) {
    const byte = bytes[index]!;
    if (byte === QUOTE) return index + 1;
    if (byte < 0x20) fail("Line breaks and tabs in text must be written as \\n and \\t.", bytes, index);
    if (byte === BACKSLASH) {
      index++;
      if (index >= bytes.length) break;
      if (bytes[index] === code("u")) {
        for (let digit = 1; digit <= 4; digit++) {
          if (!isHexDigit(bytes[index + digit])) fail("\\u needs four hex digits after it.", bytes, index);
        }
        index += 4;
      } else if (!'"\\/bfnrt'.includes(String.fromCharCode(bytes[index]!))) {
        fail("This \\ isn’t followed by a valid escape.", bytes, index);
      }
    }
    index++;
  }
  return fail("This text has no closing quote.", bytes, start);
}

const words = ["true", "false", "null"].map(encode);

function checkSimpleValue(bytes: Uint8Array, start: number): number {
  const first = bytes[start]!;
  if (first === QUOTE) return checkString(bytes, start);
  if (first !== code("-") && !isDigit(first)) {
    const word = words.find((word) => word.every((byte, index) => bytes[start + index] === byte));
    return word ? start + word.length : fail("A value should be here.", bytes, start);
  }

  let index = start;
  const skipDigits = () => {
    const from = index;
    while (isDigit(bytes[index])) index++;
    if (index === from) fail("This number isn’t complete.", bytes, start);
  };
  if (first === code("-")) index++;
  const firstDigit = index;
  skipDigits();
  if (bytes[firstDigit] === code("0") && index > firstDigit + 1) fail("Numbers can’t start with an extra 0.", bytes, start);
  if (bytes[index] === code(".")) {
    index++;
    skipDigits();
  }
  if (bytes[index] === code("e") || bytes[index] === code("E")) {
    index++;
    if (bytes[index] === code("+") || bytes[index] === code("-")) index++;
    skipDigits();
  }
  return index;
}

/** The position after a string's closing quote. Only for JSON that's already checked. */
export function endOfString(bytes: Uint8Array, start: number): number {
  let index = start + 1;
  while (index < bytes.length && bytes[index] !== QUOTE) index += bytes[index] === BACKSLASH ? 2 : 1;
  return Math.min(index + 1, bytes.length);
}

/**
 * Reformats JSON without rebuilding it, so key order, large numbers and escapes stay as written.
 * Without an indent, it removes all the space it can.
 */
export function rewriteJSON(bytes: Uint8Array, indentText: string | null): Uint8Array<ArrayBuffer> {
  checkJSON(bytes);
  const indent = indentText === null ? null : encode(indentText);
  const output = new Output(indent ? bytes.length * 1.5 : bytes.length);
  let depth = 0;
  let justOpened = false;
  let index = textStart(bytes);
  while (index < bytes.length) {
    const byte = bytes[index]!;
    if (isSpace(byte)) {
      index++;
      continue;
    }
    if (byte === CLOSE_OBJECT || byte === CLOSE_ARRAY) {
      depth--;
      if (indent && !justOpened) output.newLine(indent, depth); // Keeps {} and [] on one line.
      justOpened = false;
      output.put(byte);
      index++;
      continue;
    }
    if (justOpened && indent) output.newLine(indent, depth);
    justOpened = false;
    if (byte === QUOTE) {
      const end = endOfString(bytes, index);
      output.copy(bytes, index, end);
      index = end;
      continue;
    }
    output.put(byte);
    if (byte === OPEN_OBJECT || byte === OPEN_ARRAY) {
      depth++;
      justOpened = true;
    } else if (indent && byte === COMMA) output.newLine(indent, depth);
    else if (indent && byte === COLON) output.put(0x20);
    index++;
  }
  return output.finish();
}
