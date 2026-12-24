// Builds the extension into dist/ for Chrome and Edge, and into dist-firefox/ for Firefox.
import { cp, readFile, rm, writeFile } from "node:fs/promises";
import { build, context } from "esbuild";

const options = {
  entryPoints: { app: "src/ui/app.ts", background: "src/background.ts", worker: "src/worker.ts", "tool-worker": "src/tool-worker.ts" },
  bundle: true,
  format: "esm",
  target: ["chrome125", "firefox140"],
};

/** The code is the same. Firefox has a sidebar instead of a side panel, and runs the background script as a page. */
function firefox({ minimum_chrome_version, side_panel, background, permissions, ...manifest }) {
  return {
    ...manifest,
    browser_specific_settings: {
      gecko: {
        id: "devtoolshub@brijeshbhakta30.github.io", // Never change this, or Firefox treats it as another extension.
        strict_min_version: "140.0", // The first with the CSS highlights that color text.
        data_collection_permissions: { required: ["none"] },
      },
    },
    background: { scripts: [background.service_worker], type: background.type },
    sidebar_action: {
      default_title: manifest.name,
      default_panel: side_panel.default_path,
      default_icon: manifest.action.default_icon,
      open_at_install: false,
    },
    permissions: permissions.filter((permission) => permission !== "sidePanel"),
  };
}

// A release takes its version from its tag. Other builds use the one in package.json.
const version = process.env.EXTENSION_VERSION || JSON.parse(await readFile("package.json", "utf8")).version;
const manifest = { ...JSON.parse(await readFile("static/manifest.json", "utf8")), version };

for (const [outdir, content] of Object.entries({ dist: manifest, "dist-firefox": firefox(manifest) })) {
  await rm(outdir, { recursive: true, force: true });
  await cp("static", outdir, { recursive: true });
  await writeFile(`${outdir}/manifest.json`, JSON.stringify(content, null, 2));
  if (process.argv.includes("--watch")) await (await context({ ...options, outdir })).watch();
  else await build({ ...options, outdir });
}
