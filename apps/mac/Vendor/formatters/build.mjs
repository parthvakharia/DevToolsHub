// Bundles the formatters into one file the app can load, and collects their licenses.
import { build } from "esbuild";
import { mkdir, readFile, readdir, writeFile } from "node:fs/promises";

const output = "../../Packages/DevToolsHubKit/Sources/DevTools/Resources";
await mkdir(output, { recursive: true });

const result = await build({
  entryPoints: ["entry.mjs"],
  outfile: `${output}/formatters.js`,
  bundle: true,
  minify: true,
  format: "iife",
  platform: "browser",
  target: "safari18",
  legalComments: "none",
  metafile: true,
});

const names = new Set();
for (const path of Object.keys(result.metafile.inputs)) {
  const match = path.match(/node_modules\/((?:@[^/]+\/)?[^/]+)/);
  if (match) names.add(match[1]);
}
let notices = "DevTools Hub includes these open-source packages.\n";
for (const name of [...names].sort()) {
  const folder = `node_modules/${name}`;
  const { version } = JSON.parse(await readFile(`${folder}/package.json`, "utf8"));
  const licenses = (await readdir(folder)).filter((file) => /^(licen[cs]e|third-party)/i.test(file));
  if (licenses.length === 0) throw new Error(`No license file for ${name}`);
  notices += `\n\n==== ${name} ${version} ====\n`;
  for (const file of licenses) notices += `\n${(await readFile(`${folder}/${file}`, "utf8")).trim()}\n`;
}
await writeFile(`${output}/ThirdPartyNotices.txt`, notices);
console.log([...names].sort().join(", "));
