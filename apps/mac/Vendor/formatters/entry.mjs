import * as prettier from "prettier/standalone";
import * as babel from "prettier/plugins/babel";
import * as estree from "prettier/plugins/estree";
import * as html from "prettier/plugins/html";
import * as postcss from "prettier/plugins/postcss";
import * as yamlPlugin from "prettier/plugins/yaml";
import { parseAllDocuments } from "yaml";
import { formatTOML, tomlToJSON } from "./toml.mjs";

const plugins = [babel, estree, html, postcss, yamlPlugin];

/** Writes JSON by hand so big numbers survive and anything JSON can't hold is reported. */
function toJSON(value) {
  if (value === null || value === undefined) return "null";
  if (typeof value === "bigint") return value.toString();
  if (typeof value === "number") {
    if (!Number.isFinite(value)) throw new Error("JSON has no way to write infinity or NaN.");
    return JSON.stringify(value);
  }
  if (value instanceof Date) return JSON.stringify(value.toISOString());
  if (value instanceof Uint8Array) throw new Error("JSON has no way to write binary data.");
  if (Array.isArray(value)) return `[${value.map(toJSON).join(",")}]`;
  if (value instanceof Set) return toJSON([...value]);
  if (typeof value === "object") {
    const entries = value instanceof Map ? [...value] : Object.entries(value);
    return `{${entries.map(([key, item]) => {
      if (key !== null && typeof key === "object") throw new Error("JSON keys can’t be lists or objects.");
      return `${JSON.stringify(String(key))}:${toJSON(item)}`;
    }).join(",")}}`;
  }
  return JSON.stringify(value);
}

function yamlToJSON(text) {
  const documents = parseAllDocuments(text, { intAsBigInt: true });
  const values = [...documents].map((document) => {
    if (document.errors.length > 0) throw document.errors[0];
    return document.toJS({ mapAsMap: true });
  });
  return toJSON(values.length > 1 ? values : values[0]);
}

async function run(action, language, text, indentWidth, useTabs) {
  if (action === "toJSON") return language === "toml" ? toJSON(tomlToJSON(text)) : yamlToJSON(text);
  if (language === "toml") return formatTOML(text, useTabs ? "\t" : " ".repeat(indentWidth));
  return prettier.format(text, { parser: language, plugins, tabWidth: indentWidth, useTabs });
}

/** Called from Swift, which can't await a promise. */
globalThis.runFormatter = (action, language, text, indentWidth, useTabs, succeed, fail) => {
  run(action, language, text, indentWidth, useTabs).then(
    succeed,
    // Only the first line: the rest is a drawing of the code around the problem.
    (error) => fail(String(error?.message ?? error).split("\n")[0]),
  );
};
