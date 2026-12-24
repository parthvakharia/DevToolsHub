# Bundled formatters

Prettier formats HTML, CSS and YAML. `yaml` and `smol-toml` convert to JSON. They're combined into one file that the app runs offline in macOS's own JavaScript engine.

The built files are in `Packages/DevToolsHubKit/Sources/DevTools/Resources/` and are committed, so you only need Node.js to update them:

```sh
npm ci --ignore-scripts
npm run build
```
