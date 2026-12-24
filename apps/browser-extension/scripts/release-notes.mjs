// Writes release notes from commit messages since the previous extension tag.
//   node scripts/release-notes.mjs extension-v0.2.0
import { execFileSync } from "node:child_process";

const tag = process.argv[2];
const version = tag.replace("extension-v", "");
const git = (...args) => execFileSync("git", args, { encoding: "utf8" }).trim();
const tags = git("tag", "--list", "extension-v*", "--merged", tag, "--sort=-v:refname").split("\n").filter(Boolean);
const previous = tags[tags.indexOf(tag) + 1];
// Only commits that touch the extension. apps/chrome is where it was before.
const paths = ["apps/browser-extension", "apps/chrome"].map((path) => `:/${path}`);
const range = previous ? `${previous}..${tag}` : tag;
const subjects = git("log", "--no-merges", "--reverse", "--format=%s", range, "--", ...paths).split("\n");

// Other types, such as build and test, don't matter to people using the extension.
const sections = { breaking: "Important changes", feat: "New", fix: "Fixed", perf: "Faster" };
const groups = { breaking: [], feat: [], fix: [], perf: [] };
for (const subject of subjects) {
  const match = subject.match(/^(\w+)(?:\([^)]*\))?(!)?:\s*(.+)$/);
  if (!match) continue;
  const [, type, breaking, text] = match;
  if (breaking) groups.breaking.push(text);
  else groups[type]?.push(text);
}

const output = [];
for (const [type, title] of Object.entries(sections)) {
  if (groups[type].length) output.push(`## ${title}\n\n${groups[type].map((text) => `- ${text}`).join("\n")}`);
}
output.push(`## Install

### Chrome and Edge

Works in Chrome and Edge 125 or later.

1. Download \`DevToolsHub-Chrome-${version}.zip\` below and unzip it. Keep the folder somewhere permanent, because the browser runs the extension from it.
2. Open \`chrome://extensions\` in Chrome or \`edge://extensions\` in Edge, and turn on **Developer mode**.
3. Click **Load unpacked** and choose the unzipped folder.

To update, replace the files in that folder with the new ones and click the reload button on the extension's card.

### Firefox

Works in Firefox 140 or later.

1. Download \`DevToolsHub-Firefox-${version}.xpi\` below. If Firefox offers to install it straight away, click **Add** and skip the other steps.
2. Open \`about:addons\`, click the gear and choose **Install Add-on From File…**.
3. Choose the file and click **Add**.

To update, install the new version the same way.

Firefox's own JSON viewer blocks extensions, so the icon can't open the JSON it shows. Click **Raw Data** and **Copy** there, then paste it into DevTools Hub.`);
console.log(output.join("\n\n"));
