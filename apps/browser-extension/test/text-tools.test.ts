import assert from "node:assert/strict";
import { test } from "node:test";
import { compareText, diffItems, type DiffOptions, type DiffRow } from "../src/core/diff.ts";
import { changeText, countText, wordsOf, type TextCase, type TextOptions } from "../src/core/text.ts";

const change = (action: TextOptions["action"], text: string, options: Omit<TextOptions, "action"> = {}) => changeText(text, { action, ...options }).text;
const summary = (action: TextOptions["action"], text: string, options: Omit<TextOptions, "action"> = {}) => changeText(text, { action, ...options }).summary;
const convert = (textCase: TextCase, text: string) => change("changeCase", text, { textCase });

test("splits words", () => {
  assert.deepEqual(wordsOf("parseHTTPResponse_v2 value"), ["parse", "HTTP", "Response", "v2", "value"]);
  assert.deepEqual(wordsOf("XMLParser version2Beta"), ["XML", "Parser", "version2", "Beta"]);
  assert.deepEqual(wordsOf("SCREAMING_SNAKE kebab-case  "), ["SCREAMING", "SNAKE", "kebab", "case"]);
});

test("changes case", () => {
  const text = "user account ID";
  assert.deepEqual((["camel", "pascal", "snake", "screamingSnake", "kebab"] as const).map((textCase) => convert(textCase, text)), ["userAccountId", "UserAccountId", "user_account_id", "USER_ACCOUNT_ID", "user-account-id"]);
  assert.equal(convert("title", "userAccountId"), "User Account Id");
  assert.equal(convert("sentence", "HELLO World. again"), "Hello world. again");
  assert.equal(convert("sentence", "  42 apples"), "  42 apples");
  assert.equal(convert("sentence", "  hello"), "  Hello");
  assert.equal(convert("upper", "straße"), "STRASSE");
  assert.equal(convert("snake", "firstName\n\nlastName"), "first_name\n\nlast_name");
  assert.equal(convert("camel", "---"), "---");
  assert.equal(convert("snake", "first name, last name"), "first_name, last_name");
  assert.equal(convert("sentence", "hello, world"), "Hello, world");
});

test("changes lines and lists", () => {
  assert.equal(change("sort", "item10\nitem2\nItem1"), "Item1\nitem2\nitem10");
  assert.equal(change("sort", "a\nc\nb", { descending: true }), "c\nb\na");
  assert.equal(change("removeEmpty", "a\n\n  \nb\n"), "a\nb");
  assert.equal(change("trim", "  a  \n\tb"), "a\nb");
  assert.deepEqual(change("shuffle", "1\n2\n3\n4").split("\n").sort(), ["1", "2", "3", "4"]);
  assert.equal(change("removeDuplicates", "a\r\nb\r\na"), "a\r\nb");
  assert.equal(change("reverse", "1\r2"), "2\r1");
  assert.equal(change("removeDuplicates", "Fgd,gef,egd,Fgd"), "Fgd,gef,egd");
  assert.equal(change("sort", "b, a, c"), "a, b, c");
  assert.equal(change("sort", "b;a;c\n"), "a;b;c\n");
  assert.equal(change("removeEmpty", "a,,b, ,c"), "a,b,c");
  assert.equal(change("reverse", "1\t2\t3"), "3\t2\t1");
  assert.equal(change("sort", "x | y | a"), "a | x | y");
  assert.equal(change("removeDuplicates", "go go gadget go"), "go gadget");
  assert.equal(change("sort", "b,1\na,2"), "a,2\nb,1");
  assert.equal(change("sort", ""), "");
});

test("follows the chosen split and case", () => {
  assert.equal(change("removeDuplicates", "Apple,apple,APPLE"), "Apple,apple,APPLE");
  assert.equal(change("removeDuplicates", "Apple,apple,APPLE", { ignoreCase: true }), "Apple");
  assert.equal(change("removeDuplicates", "resume, résumé, Resume", { ignoreCase: true }), "resume, résumé");
  assert.equal(change("sort", "b,B,a,A", { ignoreCase: false }), "A,B,a,b");
  assert.equal(change("sort", "c,\nb,a", { split: "commas" }), "a,b,c");
  assert.equal(change("sort", "b, a", { split: "spaces" }), "a b,");
  assert.equal(change("sort", "b,a", { split: "lines" }), "b,a");
  assert.equal(change("changeCase", "hello world, again", { split: "lines", textCase: "snake" }), "hello_world_again");
});

test("a line break at the end isn't a line", () => {
  assert.equal(change("sort", "b\na\n"), "a\nb\n");
  assert.equal(change("reverse", "a\n\n\n"), "\n\na\n");
  assert.equal(change("reverse", "\n"), "\n");
  assert.equal(summary("removeDuplicates", "a\na\n"), "1 line, 1 duplicate removed");
});

test("trimming leaves sentences alone", () => {
  assert.equal(change("trim", "  hello   big world "), "hello   big world");
  assert.equal(change("removeEmpty", "hello  world"), "hello  world");
  assert.equal(change("trim", " a , b , c "), "a, b, c");
  assert.equal(change("trim", "a | b"), "a | b");
});

test("says what happened", () => {
  assert.equal(summary("removeDuplicates", "Fgd,gef,egd,Fgd"), "3 items, 1 duplicate removed");
  assert.equal(summary("removeDuplicates", "a,b"), "2 items, no duplicates");
  assert.equal(summary("sort", "a,  b"), "2 items, already in order");
  assert.equal(summary("removeEmpty", "a,,b"), "2 items, 1 empty removed");
  assert.equal(summary("reverse", "a b c"), "3 words reversed");
  assert.equal(summary("changeCase", "a_b", { textCase: "snake" }), "Already snake_case");
  assert.equal(summary("changeCase", "a b, c d", { textCase: "camel" }), "2 items converted to camelCase");
});

test("counts text", () => {
  assert.deepEqual(countText("Hello world\nfoo"), { characters: 15, words: 3, lines: 2, bytes: 15 });
  assert.deepEqual(countText(""), { characters: 0, words: 0, lines: 0, bytes: 0 });
  assert.deepEqual(countText("👍🏽 héllo"), { characters: 7, words: 1, lines: 1, bytes: 15 });
  assert.equal(countText("a\r\nb").characters, 3);
});

const side = (rows: DiffRow[], name: "left" | "right") => rows.flatMap((row) => (row[name] ? [row[name].spans.map(({ text }) => text).join("")] : []));

test("compares text", () => {
  const { rows, removed, added } = compareText("a\nb\nc", "a\nx\nc\nd");
  assert.deepEqual([removed, added, rows.map(({ isSame }) => isSame)], [1, 2, [true, false, true, false]]);
  assert.deepEqual(rows.at(-1), { right: { number: 4, spans: [{ text: "d", isChanged: false }] }, isSame: false });
  const [row] = compareText("let total = 5", "let total = 6").rows;
  assert.deepEqual(row!.left!.spans, [{ text: "let total = ", isChanged: false }, { text: "5", isChanged: true }]);
  assert.equal(compareText("", "").rows.length, 0);
  assert.equal(compareText("a\r\nb", "a\nb").removed, 0);
  assert.equal(compareText("A  b ", "a B", { ignoresCase: true, ignoresSpaces: true }).removed, 0);
});

test("differences always rebuild both texts", () => {
  for (let round = 0; round < 500; round++) {
    const make = () => Array.from({ length: Math.floor(Math.random() * 12) }, () => "abcdef"[Math.floor(Math.random() * 6)]).join("\n");
    const [left, right] = [make(), make()];
    const options: DiffOptions = {};
    const { rows, removed, added } = compareText(left, right, options);
    assert.equal(side(rows, "left").join("\n"), left);
    assert.equal(side(rows, "right").join("\n"), right);
    for (const row of rows) if (row.isSame) assert.deepEqual(row.left!.spans, row.right!.spans);
    assert.equal(rows.filter(({ isSame }) => isSame).length, side(rows, "left").length - removed);
    assert.equal(side(rows, "right").length - added, side(rows, "left").length - removed);
  }
});

test("hides unchanged lines", () => {
  const lines = Array.from({ length: 30 }, (_, index) => `line ${index}`);
  const { rows } = compareText(lines.join("\n"), lines.with(15, "changed").join("\n"));
  const items = diffItems(rows, { context: 3 });
  assert.deepEqual([items[0], items.length, items.at(-1)], [12, 9, 11]);
  assert.equal(diffItems(rows, { context: 3, inline: true }).length, 10);
  assert.equal(diffItems(rows).length, 30);
});

test("compares large files quickly", () => {
  const lines = Array.from({ length: 100_000 }, (_, index) => `line ${index} ${index % 7}`);
  const changed = lines.map((line, index) => (index % 1000 ? line : `${line}!`));
  const start = performance.now();
  assert.equal(compareText(lines.join("\n"), changed.join("\n")).added, 100);
  assert.ok(performance.now() - start < 3000);
});
