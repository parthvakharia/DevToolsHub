import assert from "node:assert/strict";
import { test } from "node:test";
import { decode, encode, ToolError } from "../src/core/bytes.ts";
import { checkJSON, rewriteJSON } from "../src/core/json.ts";

const format = (text: string, indent: string | null = "  ") => decode(rewriteJSON(encode(text), indent));
const isValid = (text: string) => {
  try {
    checkJSON(encode(text));
    return true;
  } catch (error) {
    assert(error instanceof ToolError);
    return false;
  }
};

test("keeps order, numbers and strings", () => {
  const source = String.raw`{"z":12345678901234567890.10,"a":[],"b":{"s":"x, {y}: \"q\""},"c":[1,2]}`;
  const formatted = format(source);
  assert.equal(formatted, String.raw`{
  "z": 12345678901234567890.10,
  "a": [],
  "b": {
    "s": "x, {y}: \"q\""
  },
  "c": [
    1,
    2
  ]
}`);
  assert.equal(format(formatted, null), source);
});

test("accepts valid JSON", () => {
  for (const text of ["{}", " [ ] ", "0", "-0.5e+10", '"a\\u00e9\\n"', '[1,{"a":[null,true,false]}]', '﻿{"é":"😀"}']) assert(isValid(text), text);
});

test("rejects invalid JSON", () => {
  for (const text of [
    "", " ", "[1,2,]", '{"a":1,}', "[01]", "[1.]", "[-]", "[1e]", "{a:1}", '{"a" 1}', '{"a":}', "[1 2]", "[1}", '{"a":1]', "[", "]", '"a', '"a\nb"',
    '"\\x"', '"\\u12g4"', '"\\u12', '"\\', "tru", "truex", "[1] 2", "NaN", '{"a"', "[,1]", '{"a":]}', "[".repeat(600) + "]".repeat(600),
  ]) assert(!isValid(text), text);
});

test("says where the mistake is", () => {
  assert.throws(() => checkJSON(encode('{\n"é" 2}')), { message: "Invalid JSON near line 2, column 5. A : is missing after the key.", offset: 7 });
});

test("agrees with JSON.parse on damaged text", () => {
  const source = String.raw`{"a":[1,-2.5e3,"x\"é",{"b":null}],"c":{"d":[true,false,[]]}}`;
  const pick = (count: number) => Math.floor(Math.random() * count);
  let valid = 0;
  for (let round = 0; round < 50_000; round++) {
    const characters = [...source];
    for (let change = pick(3); change >= 0; change--) characters[pick(characters.length)] = source[pick(source.length)]!;
    const text = characters.join("").slice(0, pick(8) ? undefined : pick(source.length));
    let expected: unknown;
    try {
      expected = JSON.parse(text);
    } catch {}
    assert.equal(isValid(text), expected !== undefined, text);
    if (expected === undefined) continue;
    valid++;
    assert.deepEqual(JSON.parse(format(text)), expected);
    assert.deepEqual(JSON.parse(format(text, null)), expected);
  }
  assert(valid > 100);
});
