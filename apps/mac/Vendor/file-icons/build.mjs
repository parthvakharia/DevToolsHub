// Packs the file icons and the rules for choosing them into one file the app can load.
import { mkdir, readFile, writeFile } from "node:fs/promises";

const theme = "node_modules/material-icon-theme";
const output = "../../Packages/DevToolsHubKit/Sources/Clipboard/Resources";
await mkdir(output, { recursive: true });

const manifest = JSON.parse(await readFile(`${theme}/dist/material-icons.json`, "utf8"));
const lowercased = (map) =>
  Object.fromEntries(Object.entries(map).map(([key, icon]) => [key.toLowerCase(), icon]));
const extensions = lowercased(manifest.fileExtensions);
// Some rules include a folder, such as ".github/labeler.yml". We only look at names.
const names = lowercased(Object.fromEntries(
  Object.entries(manifest.fileNames).filter(([name]) => !name.includes("/"))));

const icons = {};
const used = new Set([manifest.file, manifest.folder, ...Object.values(extensions), ...Object.values(names)]);
for (const name of [...used].sort()) {
  const path = manifest.iconDefinitions[name].iconPath.split("/icons/")[1];
  icons[name] = (await readFile(`${theme}/icons/${path}`, "utf8")).trim();
}
await writeFile(`${output}/file-icons.json`, JSON.stringify({
  file: manifest.file, folder: manifest.folder, extensions, names, icons,
}));

const { version } = JSON.parse(await readFile(`${theme}/package.json`, "utf8"));
await writeFile(`${output}/FileIconsLicense.txt`,
  `File icons: material-icon-theme ${version}\n\n${(await readFile(`${theme}/LICENSE`, "utf8")).trim()}\n`);
console.log(`${used.size} icons`);
