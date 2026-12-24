import assert from "node:assert/strict";
import { test } from "node:test";
import { decode, encode, ToolError } from "../src/core/bytes.ts";
import { detectLanguage, format as formatAs } from "../src/core/format.ts";
import { checkXML, rewriteXML } from "../src/core/xml.ts";

const format = (text: string, indent: string | null = "  ") => decode(rewriteXML(encode(text), indent));
const source = '<?xml version="1.0" encoding="UTF-16"?><a  x="1 > 0"><!-- n --><b>t <i>m</i></b><c/><d> </d></a>';

test("formats without touching text", () => {
  const formatted = format(source);
  assert.equal(formatted, `<?xml version="1.0" encoding="UTF-16"?>
<a x="1 > 0">
  <!-- n -->
  <b>t <i>m</i></b>
  <c/>
  <d> </d>
</a>
`);
  assert.equal(format(formatted), formatted);
});

test("minifies", () => {
  assert.equal(format(format(source, "\t"), null), '<?xml version="1.0" encoding="UTF-16"?><a x="1 > 0"><b>t <i>m</i></b><c/><d> </d></a>');
});

test("respects preserved space", () => {
  const text = '<a xml:space="preserve"> <b/> </a>';
  assert.equal(format(text, null), text);
});

test("accepts well-formed XML", () => {
  for (const text of [
    "<a/>", "﻿<a/>", "<a b='1' c=\"2\"/>", "<é>日本</é>", "<a>&amp;&#65;&#x1F600;</a>", "<a><![CDATA[<&]]></a>", "<!-- c --><a/><!-- d -->\n",
    '<!DOCTYPE a [<!ENTITY x "y"><!-- ] > -->]><a>&x;</a>', "<?pi a?><a/>", "<n:a xmlns:n='u' />", "<a></a >", "<a b='>'/>",
  ]) checkXML(encode(text));
});

test("rejects mistakes", () => {
  for (const [text, reason] of [
    ["<a>\n <b></a>", "line 2, column 5. A closing tag doesn’t match its opening tag."], ["<a>", "The document ends too early."], ["", "ends too early"],
    ["<a/><b/>", "extra content"], ["<a/>x", "extra content"], ["x", "starts with"], ["<a b/>", "no value"], ["<a b=1/>", "need quotes"],
    ["<a b='1' b='2'/>", "b is repeated"], ["<a b='1'c='2'/>", "space is missing"], ["<a b='<'/>", "&lt;"], ["<a b='1/>", "closing quote"],
    ["<a>&</a>", "&amp;"], ["<a>&x;</a>", "isn’t defined"], ["<a>&#0;</a>", "valid character"], ["<a>]]></a>", "]]&gt;"], ["<a><!-- -- --></a>", "--"],
    ["<a><!-- </a>", "comment isn’t closed"], ["<a><![CDATA[</a>", "CDATA isn’t closed"], ["</a>", "no opening tag"], ["<a", "isn’t closed"],
    ["<a>< b</a>", "&lt;"], [" <?xml version='1.0'?><a/>", "very start"], ["<a>\u0001</a>", "isn’t allowed"], ["<a/><!DOCTYPE a>", "before the first"],
  ] as const) {
    assert.throws(() => checkXML(encode(text)), (error) => error instanceof ToolError && error.message.includes(reason), text);
  }
});

test("reports every mistake instead of crashing, and formatting is stable", () => {
  const sample = `<?xml version="1.0"?><!DOCTYPE a><a x="1" y='2'><b>t&amp;u</b><!-- c --><c><d/><![CDATA[x]]></c></a>`;
  const pick = (count: number) => Math.floor(Math.random() * count);
  for (let round = 0; round < 30_000; round++) {
    const characters = [...sample];
    for (let change = pick(3); change >= 0; change--) characters[pick(characters.length)] = sample[pick(sample.length)]!;
    const text = characters.join("").slice(0, pick(8) ? undefined : pick(sample.length));
    let formatted: string;
    try {
      formatted = format(text);
    } catch (error) {
      assert(error instanceof ToolError, `${text}\n${error}`);
      continue;
    }
    assert.equal(format(formatted), formatted, text);
  }
});

test("detects the language", () => {
  for (const text of ['{"a":1}', "\n [1, 2]", "hello", ""]) assert.equal(detectLanguage(encode(text)), "json");
  for (const text of ["<a/>", "﻿ \n<a/>"]) assert.equal(detectLanguage(encode(text)), "xml");
});

test("explains that HTML isn't supported", () => {
  assert.throws(() => formatAs(encode("<!doctype html><br>"), "xml", null), /This is HTML/);
});
