import assert from "node:assert/strict";
import { test } from "node:test";
import { decodeBase64, encodeBase64, textIn } from "../src/core/base64.ts";
import { decode, encode, ToolError } from "../src/core/bytes.ts";
import { decodeJWT, timeStatus } from "../src/core/jwt.ts";

test("encodes both Base64 alphabets", () => {
  const bytes = Uint8Array.of(0xfb, 0xff, 0xfe, 0xff);
  assert.equal(encodeBase64(bytes), "+//+/w==");
  assert.equal(encodeBase64(bytes, true), "-__-_w");
});

test("decodes common forms of Base64", () => {
  for (const text of ["aGk=", "aGk", " aG\nk= ", "data:text/plain;base64,aGk="]) assert.equal(decode(decodeBase64(text)), "hi");
  const bytes = crypto.getRandomValues(new Uint8Array(60_000));
  assert.deepEqual(decodeBase64(encodeBase64(bytes, true)), bytes);
});

test("rejects bad Base64", () => {
  for (const text of ["a", "aGk==", "a=Gk", "aG!k", "data:text/plain,hi"]) assert.throws(() => decodeBase64(text), ToolError, text);
  assert.throws(() => decodeBase64("aG😀k"), /“😀”/);
});

test("tells text from other data", () => {
  assert.equal(textIn(encode("é\n")), "é\n");
  assert.equal(textIn(Uint8Array.of(0xff, 0xfe)), undefined);
  assert.equal(textIn(Uint8Array.of(0x50, 0)), undefined);
});

// Example from RFC 7515, appendix A.1.
const token = "eyJ0eXAiOiJKV1QiLA0KICJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJqb2UiLA0KICJleHAiOjEzMDA4MTkzODAsDQogImh0dHA6Ly9leGFtcGxlLmNvbS9pc19yb290Ijp0cnVlfQ.dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";

test("decodes the standard JWT example", () => {
  const jwt = decodeJWT(`Bearer ${token}`);
  assert.equal(jwt.algorithm, "HS256");
  assert.equal(jwt.payload, '{\n  "iss": "joe",\n  "exp": 1300819380,\n  "http://example.com/is_root": true\n}');
  assert.equal(jwt.expires?.getTime(), 1_300_819_380_000);
  assert.equal(timeStatus(jwt), "expired");
  assert.equal(timeStatus(jwt, new Date(1_300_000_000_000)), "active");
});

test("reads JWT dates", () => {
  const make = (payload: string) => decodeJWT(`e30.${encodeBase64(encode(payload), true)}.`);
  assert.equal(timeStatus(make("{}")), "noExpiry");
  assert.equal(timeStatus(make('{"nbf":99999999999}')), "notYetValid");
  assert.equal(make('{"exp":true,"iat":1e300}').expires, undefined);
  assert.match(make('{"id":12345678901234567890}').payload, /12345678901234567890/);
});

test("rejects malformed JWTs", () => {
  for (const text of ["", "abc", "a.b", "e30.e30.!", "a.b.c.d.e", "W10.e30."]) assert.throws(() => decodeJWT(text), ToolError, text);
});
