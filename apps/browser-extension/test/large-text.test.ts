import assert from "node:assert/strict";
import { test } from "node:test";
import { decode, encode, finish } from "../src/core/bytes.ts";
import { findRows, lastAtOrBefore } from "../src/core/rows.ts";
import { search } from "../src/core/search.ts";
import { JSONTree, type Path } from "../src/core/tree.ts";

const makeTree = (text: string) => {
  const tree = new JSONTree(encode(text));
  finish(tree.open([]));
  return tree;
};
const rowsOf = (tree: JSONTree) => Array.from({ length: tree.rowCount }, (_, index) => tree.row(index));

test("rows cover the whole text without splitting characters", () => {
  for (const text of ["", "a", "a\n", "\n\n", "ab\r\ncd", "x".repeat(25), "日本語日本語\ncafé 😀😀\tz"]) {
    const bytes = encode(text);
    const starts = finish(findRows(bytes, 10));
    const pieces = [...starts].map((start, index) => decode(bytes, start, starts[index + 1]));
    assert.equal(pieces.join(""), text);
    assert(pieces.every((piece) => !piece.includes("�") && [...piece.trimEnd()].length <= 10));
  }
  assert.deepEqual([...finish(findRows(encode("x".repeat(25)), 10))], [0, 10, 20]);
});

test("finds the row at a position", () => {
  const starts = Uint32Array.of(0, 5, 9);
  assert.deepEqual([0, 4, 5, 8, 9, 99].map((position) => lastAtOrBefore(starts, position)), [0, 0, 1, 1, 2, 2]);
});

test("search ignores case for A to Z", () => {
  assert.deepEqual([...finish(search(encode("Aa é É aA"), "aa"))], [0, 9]);
  assert.deepEqual([...finish(search(encode("é É"), "É"))], [3]);
  assert.deepEqual([...finish(search(encode("aaaa"), "aa"))], [0, 2]);
  assert.equal(finish(search(encode("abc"), "")).length, 0);
  assert.equal(finish(search(encode("ab"), "abc")).length, 0);
});

test("the tree opens one level at first", () => {
  const tree = makeTree(String.raw` { "a" : [1, 2] , "b c":{"d":"x\"y"}, "e":null } `);
  assert.deepEqual(rowsOf(tree).map((row) => [row.key, row.kind, row.childCount]), [
    ["", "object", 3], ['"a"', "array", undefined], ['"b c"', "object", undefined], ['"e"', "null", undefined],
  ]);
  assert.equal(makeTree("[]").rowCount, 1);
  assert.equal(makeTree("42").rowCount, 1);
});

test("the tree opens and closes items", () => {
  const tree = makeTree(String.raw`{"a":[1,2],"b c":{"d":["x\"y",{"k":5}]},"e":null}`);
  for (const path of [[1], [0], [1, 0]]) finish(tree.open(path));
  const rows = rowsOf(tree);
  assert.deepEqual(rows.map((row) => row.path), [[], [0], [0, 0], [0, 1], [1], [1, 0], [1, 0, 0], [1, 0, 1], [2]]);
  rows.forEach((row, index) => assert.equal(tree.indexOf(row.path), index));
  assert.equal(tree.preview(rows[6]!), String.raw`"x\"y"`);
  assert.equal(tree.preview(rows[2]!), "1");
  assert.equal(tree.valueText(rows[4]!), String.raw`{"d":["x\"y",{"k":5}]}`);
  assert.equal(tree.pathText(rows[7]!.path), '$["b c"].d[1]');
  tree.close([1]);
  assert.equal(tree.rowCount, 6);
  assert.equal(tree.indexOf([1, 0]), undefined);
  tree.close([]);
  assert.equal(tree.rowCount, 1);
});

test("the tree matches JSON.parse on random documents", () => {
  const pick = (count: number) => Math.floor(Math.random() * count);
  const make = (depth: number): unknown => {
    const kind = pick(depth > 4 ? 4 : 6);
    if (kind < 4) return [pick(1000), '"}],\\', null, pick(2) === 0][kind];
    const items = Array.from({ length: pick(5) }, () => make(depth + 1));
    return kind === 4 ? items : Object.fromEntries(items.map((item, index) => [`k"${index}`, item]));
  };
  for (let round = 0; round < 1000; round++) {
    const value = [make(0), make(0)];
    const text = JSON.stringify(value, null, pick(3));
    const tree = makeTree(text);
    for (let index = 0; index < tree.rowCount; index++) finish(tree.open(tree.row(index).path)); // Opens everything.
    const expected: [Path, unknown][] = [];
    const visit = (item: unknown, path: Path) => {
      expected.push([path, item]);
      if (item && typeof item === "object") Object.values(item).forEach((child, index) => visit(child, [...path, index]));
    };
    visit(value, []);
    assert.deepEqual(rowsOf(tree).map((row) => [row.path, JSON.parse(tree.valueText(row))]), expected);
    expected.forEach(([path], index) => assert.equal(tree.indexOf(path), index));
  }
});

test("the tree reveals the item at a position", () => {
  const text = '{"a":[1,{"deep":"needle"}],"b":{"k":2}, "needle":0 }';
  const reveal = (position: number) => {
    const tree = makeTree(text);
    const path = finish(tree.reveal(position));
    assert.notEqual(tree.indexOf(path), undefined);
    return path;
  };
  assert.deepEqual([...finish(search(encode(text), "NEEDLE"))].map(reveal), [[0, 1, 0], [2]]);
  assert.deepEqual(reveal(0), []);
  for (let position = 0; position < text.length; position++) reveal(position);
});

test("long values are cut between characters", () => {
  const tree = makeTree(`["${"é".repeat(5000)}"]`);
  const preview = tree.preview(tree.row(1));
  assert(preview.endsWith("é…") && preview.length < 700);
});
