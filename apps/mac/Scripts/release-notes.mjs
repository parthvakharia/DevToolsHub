// Writes release notes from commit messages since the previous version tag.
//   node Scripts/release-notes.mjs v0.2.0
import { execFileSync } from "node:child_process";

const tag = process.argv[2];
const git = (...args) => execFileSync("git", args, { encoding: "utf8" }).trim();
const tags = git("tag", "--list", "v*", "--merged", tag, "--sort=-v:refname").split("\n").filter(Boolean);
const previous = tags[tags.indexOf(tag) + 1];
// Only commits that touch the Mac app. The other folders are where it was before it moved to apps/mac.
const paths = ["apps/mac", "App", "Packages", "Config", "DevToolsHub.xcodeproj"].map((path) => `:/${path}`);
const range = previous ? `${previous}..${tag}` : tag;
const subjects = git("log", "--no-merges", "--reverse", "--format=%s", range, "--", ...paths).split("\n");

// Other types, such as build and test, don't matter to people using the app.
const sections = { feat: "New", fix: "Fixed", perf: "Faster" };
const groups = { breaking: [], feat: [], fix: [], perf: [] };
for (const subject of subjects) {
  const match = subject.match(/^(\w+)(?:\([^)]*\))?(!)?:\s*(.+)$/);
  if (!match) continue;
  const [, type, breaking, text] = match;
  if (breaking) groups.breaking.push(text);
  else groups[type]?.push(text);
}

const output = [];
for (const [type, title] of Object.entries({ breaking: "Important changes", ...sections })) {
  if (groups[type].length) output.push(`## ${title}\n\n${groups[type].map((text) => `- ${text}`).join("\n")}`);
}
output.push(`## Install

Works on Apple silicon and Intel Macs with macOS 15 or later.

1. Download the \`.dmg\` below.
2. macOS blocks it because the app isn't notarized by Apple. To allow it, run this in **Terminal**:
   \`\`\`sh
   xattr -d com.apple.quarantine ~/Downloads/DevToolsHub-${tag.slice(1)}.dmg
   \`\`\`
3. Open the \`.dmg\` and drag **DevTools Hub** to **Applications**.

Prefer not to use Terminal? See the [install steps](https://github.com/brijeshbhakta30/DevToolsHub#install).`);
console.log(output.join("\n\n"));
