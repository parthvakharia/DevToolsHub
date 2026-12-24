import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import { test } from "node:test";
import { encode, ToolError } from "../src/core/bytes.ts";
import { contrast, fromHSL, hexOf, hslOf, parseColor, rgbOf, swiftUIOf, toHSL, white } from "../src/core/color.ts";
import { checksumLine, expectedChecksum, hashAll, hashAlgorithms, matchingAlgorithm } from "../src/core/hash.ts";
import { makePassword, makeUUIDs, passwordEntropy, type PasswordOptions } from "../src/core/random.ts";
import { testRegex } from "../src/core/regex.ts";
import { decodeURL, encodeURL, splitURL, type URLMode } from "../src/core/url.ts";

test("makes UUIDs", () => {
  const options = { version: 4, count: 3, uppercase: false, hyphens: true } as const;
  for (const id of makeUUIDs(options)) assert.match(id, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
  const batch = makeUUIDs({ ...options, version: 7, count: 1000 }, 0x0123456789ab);
  for (const id of batch) assert.match(id, /^01234567-89ab-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
  assert.deepEqual(batch.toSorted(), batch);
  assert.equal(new Set(batch).size, 1000);
  assert.match(makeUUIDs({ ...options, uppercase: true, hyphens: false })[0]!, /^[0-9A-F]{32}$/);
  assert.equal(makeUUIDs({ ...options, count: 5000 }).length, 1000);
  assert.equal(makeUUIDs({ ...options, count: NaN }).length, 1);
});

test("makes passwords", () => {
  const all: PasswordOptions = { length: 4, lowercase: true, uppercase: true, digits: true, symbols: true, avoidsLookalikes: false };
  for (let count = 0; count < 200; count++) {
    const password = makePassword(all)!;
    assert.equal(password.length, 4);
    for (const kind of [/[a-z]/, /[A-Z]/, /\d/, /[^a-zA-Z\d]/]) assert.match(password, kind);
  }
  assert.doesNotMatch(makePassword({ ...all, length: 128, avoidsLookalikes: true })!, /[O0oIl1|]/);
  const none = { ...all, lowercase: false, uppercase: false, digits: false, symbols: false };
  assert.equal(makePassword(none), undefined);
  assert.equal(passwordEntropy(none), 0);
  assert.ok(Math.abs(passwordEntropy({ ...none, digits: true, length: 10 }) - 10 * Math.log2(10)) < 1e-9);
  // Two kinds: all passwords, without those that have only one of them.
  assert.ok(Math.abs(passwordEntropy({ ...none, digits: true, lowercase: true }) - Math.log2(36 ** 4 - 26 ** 4 - 10 ** 4)) < 1e-9);
  assert.ok(Number.isFinite(passwordEntropy({ ...all, length: 128 })));
});

test("hashes like Node.js", async () => {
  const name = (algorithm: string) => algorithm.replace("SHA-", "sha").toLowerCase();
  for (const size of [0, 1, 3, 55, 56, 63, 64, 65, 119, 120, 1000, 65_537]) {
    const data = Uint8Array.from({ length: size }, (_, index) => (index * 7) % 251);
    const hashes = await hashAll(data);
    for (const algorithm of hashAlgorithms) assert.equal(hashes[algorithm], createHash(name(algorithm)).update(data).digest("hex"), `${algorithm}, ${size}`);
    for (const keySize of [0, 3, 64, 65, 200]) {
      const key = new Uint8Array(keySize).fill(9);
      const codes = await hashAll(data, key);
      for (const algorithm of hashAlgorithms) assert.equal(codes[algorithm], createHmac(name(algorithm), key).update(data).digest("hex"), `HMAC ${algorithm}, ${size}, ${keySize}`);
    }
  }
});

test("finds checksums", async () => {
  const hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
  for (const text of [`${hash}  a.iso`, `${hash} *a.iso`, `SHA256 (a.iso) = ${hash.toUpperCase()}`, `  ${hash}\n`]) assert.equal(expectedChecksum(text), hash);
  for (const text of ["", "not a hash", "abc123"]) assert.equal(expectedChecksum(text), undefined);
  assert.equal(matchingAlgorithm("A9993E364706816ABA3E25717850C26C9CD0D89D", await hashAll(encode("abc"))), "SHA-1");
  assert.equal(matchingAlgorithm("deadbeef", await hashAll(encode("abc"))), undefined);
  assert.equal(checksumLine("app.dmg", "1111  myapp.dmg\n2222  app.dmg.zip\r\n3333 *app.dmg\r\n"), "3333 *app.dmg");
  assert.match(checksumLine("app (1).dmg", "SHA256 (other.iso) = aaaa\nSHA256 (app (1).dmg) = bbbb")!, /bbbb$/);
  assert.match(checksumLine("app.dmg", "cccc  ./dist/app.dmg")!, /^cccc/);
  assert.equal(checksumLine("missing", "1111  myapp.dmg"), undefined);
});

test("encodes URLs", () => {
  const cases: [string, URLMode, string][] = [
    ["a b&c=d/é?", "component", "a%20b%26c%3Dd%2F%C3%A9%3F"],
    ["-_.!~*'()", "component", "-_.!~*'()"],
    ["https://x.com/a b?q=1&r=é#top", "whole", "https://x.com/a%20b?q=1&r=%C3%A9#top"],
    ["https://x.com/a%20b?p=100%", "whole", "https://x.com/a%20b?p=100%25"],
    ["%zz%4", "whole", "%25zz%254"],
    ["%é1", "whole", "%25%C3%A91"],
    ["http://[::1]/👍", "whole", "http://[::1]/%F0%9F%91%8D"],
    ["a b+c*", "form", "a+b%2Bc%2A"],
    ["\ud800", "component", "%EF%BF%BD"],
  ];
  for (const [text, mode, expected] of cases) assert.equal(encodeURL(text, mode), expected, text);
  for (const mode of ["component", "whole", "form"] as const) {
    for (const text of ["", "hello world", "a&b=c/d?e#f", "ünïcödé 日本 👍", "+ plus +", "line\nbreak", "50%%"]) assert.equal(decodeURL(encodeURL(text, mode), mode), text);
  }
  assert.equal(decodeURL("a+b", "component"), "a+b");
  for (const text of ["100%", "%FF"]) assert.throws(() => decodeURL(text, "component"), ToolError);
});

test("splits URLs", () => {
  const { parts, query } = splitURL(" https://user:pw@example.com:8080/p/a%20b?x=1&y=a+b%20c&flag&empty=&x=2#frag ")!;
  assert.deepEqual(Object.fromEntries(parts), { Scheme: "https", User: "user", Password: "••••••", Host: "example.com", Port: "8080", Path: "/p/a b", Fragment: "frag" });
  assert.deepEqual(query, [["x", "1"], ["y", "a b c"], ["flag", undefined], ["empty", ""], ["x", "2"]]);
  for (const text of ["just some text", "", "example.com/path"]) assert.equal(splitURL(text), undefined);
  assert.deepEqual(splitURL("mailto:a@b.com")!.parts, [["Scheme", "mailto"], ["Path", "a@b.com"]]);
  assert.deepEqual(splitURL("http://[::1]:3000")!.parts, [["Scheme", "http"], ["Host", "[::1]"], ["Port", "3000"]]);
  assert.deepEqual(splitURL("ftp://me@host/%zz")!.parts, [["Scheme", "ftp"], ["User", "me"], ["Host", "host"], ["Path", "/%zz"]]);
});

test("reads and writes colors", () => {
  const cases: Record<string, string> = {
    "#ff8000": "#FF8000", FF8000: "#FF8000", "#f80": "#FF8800", "#0f08": "#00FF0088", "#11223344": "#11223344", "0xABCDEF": "#ABCDEF",
    "rgb(255, 0, 0)": "#FF0000", "rgb(255 128 0 / 50%)": "#FF800080", "rgba(0,0,255,0.5)": "#0000FF80", "rgb(100%, 0%, 0%)": "#FF0000",
    "hsl(120, 100%, 50%)": "#00FF00", "hsl(240deg 100% 50%)": "#0000FF", "hsl(-120, 100%, 50%)": "#0000FF", "hsla(0, 0%, 100%, .25)": "#FFFFFF40",
  };
  for (const [text, hex] of Object.entries(cases)) assert.equal(hexOf(parseColor(text)!), hex, text);
  for (const text of ["", "#12", "#12345", "#ggg", "red", "#1234567", "rgb(300,0,0)", "rgb(1,2)", "rgb(1,2,3,4,5)", "hsl(0, 50, 50)", "rgb(a,b,c)", "rgb(1,2,3", "rgbx(1,2,3)", "rgba(0,0,0,2)"]) {
    assert.equal(parseColor(text), undefined, text);
  }
  const orange = parseColor("#ff8000")!;
  assert.deepEqual([rgbOf(orange), hslOf(orange), swiftUIOf(white)], ["rgb(255 128 0)", "hsl(30 100% 50%)", "Color(red: 1, green: 1, blue: 1)"]);
  assert.equal(rgbOf(parseColor("#00000080")!), "rgb(0 0 0 / 0.502)");
  for (let step = 0; step < 4096; step++) {
    const hex = `#${((step * 4099) % 0x1000000).toString(16).padStart(6, "0").toUpperCase()}`;
    assert.equal(hexOf(fromHSL(...toHSL(parseColor(hex)!))), hex);
  }
});

test("measures contrast", () => {
  const black = parseColor("#000")!;
  assert.ok(Math.abs(contrast(black, white) - 21) < 1e-9);
  assert.equal(contrast(white, white), 1);
  assert.ok(Math.abs(contrast(parseColor("#777")!, white) - 4.48) < 0.01);
  assert.ok(contrast(parseColor("#767676")!, white) >= 4.5);
  assert.ok(contrast(parseColor("#00000080")!, white) < 5);
});

test("tests regular expressions", () => {
  const result = testRegex("(?<year>\\d{4})-(\\d{2})", "", "2024-01 and 1999-12", "${year}/$2");
  assert.deepEqual(result.matches.map(({ value, start }) => [value, start]), [["2024-01", 0], ["1999-12", 12]]);
  assert.deepEqual(result.matches[1]!.groups, [{ name: "year", value: "1999" }, { name: "$2", value: "12" }]);
  assert.equal(result.replaced, "2024/01 and 1999/12");
  assert.deepEqual(testRegex("(a)|(b)", "", "b").matches[0]!.groups.map(({ value }) => value), [undefined, "b"]);
  assert.equal(testRegex("^B", "im", "a\nb").matches.length, 1);
  assert.equal(testRegex("a.b", "s", "a\nb").matches.length, 1);
  assert.equal(testRegex("x*", "", "abc").matches.length, 4);
  assert.deepEqual(testRegex("[(](?:x)(?<=x)\\((?<n>y)", "", "(x(y").matches[0]!.groups, [{ name: "n", value: "y" }]);
  for (const pattern of ["(", "[a-", "*a", "\\"]) assert.throws(() => testRegex(pattern, "", "x"), ToolError, pattern);
  const cut = testRegex("a", "", "aaaa", "b", 1);
  assert.deepEqual([cut.matches.length, cut.isCut, cut.replaced], [1, true, "bbbb"]);
});

test("replaces like JavaScript", () => {
  for (const [pattern, text, template] of [["(\\w+)@(\\w+)", "me@home, you@work", "$2:$1$$"], ["x*", "abc", "-"], ["é", "café é", "$&$&"], ["(a)", "a", "$10$2"], ["(?<n>a)(b)?", "a", "$<n>$2!"]] as const) {
    assert.equal(testRegex(pattern, "", text, template).replaced, text.replace(new RegExp(pattern, "g"), template));
  }
  assert.equal(testRegex("(a)", "", "a", "$10").replaced, "a0");
  assert.equal(testRegex("\\d+", "", "a1b22", "[$0]").replaced, "a[1]b[22]");
  assert.equal(testRegex("(?<y>a)", "", "a", "${y}0$<y>${z}").replaced, "a0a${z}");
});
