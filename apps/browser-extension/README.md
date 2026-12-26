# DevTools Hub for Chrome, Edge and Firefox

The developer tools from DevTools Hub, beside any page in your browser: JSON and XML, JWT, Base64, UUIDs, passwords, diff, timestamps, regular expressions, hashes, URLs, cron, colors, text and QR codes. Everything stays on your computer: the extension's own rules block it from connecting to the internet.

## What it does

- **Open a page's JSON or XML:** click the DevTools Hub icon while looking at it.
- **Panel or full tab:** it opens in a panel beside the page, which you can drag wider. **Open in tab** gives it the whole window and **Open in panel** moves it back, along with your work. It opens in the same place next time.
- **Right-click selected text** to format it, decode it as a JWT, Base64 or a URL, convert a timestamp or color, hash it, sort it or make a QR code.
- **Formatter:** paste, drop or open a file. JSON can be shown as a tree, and the search looks in both sides. Key order and large numbers stay exactly as written.
- **JWT:** shows the header, payload and dates, checks the signature with your key, and signs new tokens.
- **Base64:** decodes and encodes text, including the URL-safe kind.
- **UUID and Password:** make up to 1,000 random (v4) or time-ordered (v7) UUIDs, or a password with the length and characters you choose.
- **Diff:** compares two texts, inline or side by side, and marks the changed words.
- **Timestamp:** converts Unix time and dates between formats and time zones.
- **Regex Tester:** uses JavaScript's own regular expressions, shows matches and groups, and previews a replace. A pattern that takes over 3 seconds is stopped.
- **Hash:** MD5, SHA and HMAC for text and files up to 1 GB, and checks a checksum you paste.
- **URL:** encodes, decodes and splits a URL into its parts.
- **Cron:** explains a schedule in words and lists its next runs.
- **Color:** converts HEX, RGB and HSL, picks a color from the screen, and checks contrast.
- **Text:** sorts, removes duplicates from and changes the case of lines or lists such as `b, a, c`, and counts words.
- **QR Code:** makes a code you can copy or save.

The Mac app does a few things the extension doesn't: formatting HTML, CSS, YAML and TOML, Base64 for files, and hashing files over 1 GB.

Files of around 100 MB work. For documents that large, open the file instead of viewing it in a tab first, because the browser itself can stop responding while showing it.

## Install

### Chrome and Edge

Needs version 125 or later. Add it from the [Chrome Web Store](https://chromewebstore.google.com/detail/devtools-hub/pdgamfekjldlmfngjnmjdlodohcjhmmj), which also keeps it up to date. In Edge, allow extensions from other stores when it asks.

To install a release by hand instead:

1. Download the `DevToolsHub-Chrome` zip from the newest browser extension release on the [releases page](https://github.com/brijeshbhakta30/DevToolsHub/releases), and unzip it. Keep the folder somewhere permanent, because the browser runs the extension from it.
2. Open `chrome://extensions` in Chrome or `edge://extensions` in Edge, and turn on **Developer mode**.
3. Click **Load unpacked** and choose the unzipped folder.

To update a copy installed by hand, replace the files in that folder with the new ones and click the reload button on the extension's card.

### Firefox

Needs version 140 or later, and the `DevToolsHub-Firefox` file from the same [releases page](https://github.com/brijeshbhakta30/DevToolsHub/releases), which ends in `.xpi`.

1. Open `about:addons`, click the gear and choose **Install Add-on From File…**.
2. Choose the file and click **Add**.

To update, install the new version the same way.

A few things differ in Firefox:

- **JSON pages:** Firefox's own JSON viewer blocks extensions, so the icon can't open what it shows. Click **Raw Data** and **Copy** there, then paste it into DevTools Hub. Or turn the viewer off: set `devtools.jsonview.enabled` to `false` in `about:config`.
- **Moving to a tab:** the sidebar stays open until you click **Close sidebar**, because Firefox closes it only after a click.
- **Color:** there's no button to pick a color from the screen.

## Build it yourself

You need Node.js 24 or later.

```sh
cd apps/browser-extension
npm install
npm run build
```

This makes `dist/` for Chrome and Edge, and `dist-firefox/` for Firefox. The code is the same, and `build.mjs` changes the manifest for Firefox. In Chrome or Edge, load the `dist` folder as described above. In Firefox, open `about:debugging#/runtime/this-firefox`, click **Load Temporary Add-on…** and choose `dist-firefox/manifest.json`. Firefox removes it when you quit, because Mozilla hasn't signed it. After changing the code, build again and click the reload button in the browser.

## Make a release

1. Merge everything into `main` and push it.
2. Tag the version and push the tag:
   ```sh
   git tag extension-v0.1.0
   git push origin extension-v0.1.0
   ```
3. GitHub tests and builds the extension for each browser, has Mozilla sign the Firefox one, then creates a draft release with notes from the commit messages.
4. Try the draft's downloads, then publish it. Keep its label as **Pre-release**, not **Latest**: the Mac app's update check and the website's download button use the repository's latest release, which must stay a Mac one.

The version comes from the tag, so there's no file to change. Mozilla accepts each version only once, so if a release fails after signing, use the next number.

Signing needs two repository secrets, `AMO_JWT_ISSUER` and `AMO_JWT_SECRET`, from the project's [Mozilla API keys](https://addons.mozilla.org/developers/addon/api/key/). It doesn't list the extension on Mozilla's site.

### Chrome Web Store

Chrome installs extensions without developer mode only from its store. Edge can install from there too.

The first version has to be uploaded by hand in the [Developer Dashboard](https://chrome.google.com/webstore/devconsole), using the text and pictures in `store/`. After that, publishing an extension release on GitHub sends its zip to the store for review. To turn that on:

1. In [Google Cloud](https://console.cloud.google.com), create a project, enable the **Chrome Web Store API**, and create a service account with a JSON key.
2. In the Developer Dashboard, add the service account's email under **Account**.
3. On GitHub, under **Settings > Secrets and variables > Actions**, add the whole JSON key as the secret `CHROME_SERVICE_ACCOUNT`. Add two variables: `CHROME_PUBLISHER_ID`, from the dashboard's publisher settings, and `CHROME_EXTENSION_ID`, the 32 letters in the extension's store address.

### On your own computer

To build the zips on your own computer, run `npm install` once, then `scripts/build-release.sh 0.1.0`. They're saved in `build/release/`.

## Permissions

| Permission | Why |
| --- | --- |
| `activeTab`, `scripting` | Read the page you're on, only when you click the icon or a menu item |
| `contextMenus` | Add the right-click items |
| `storage` | Remember whether to open as a panel or a tab, and pass the selected text to it. The text stays in memory and is removed once read |
| `sidePanel` | Open beside the page. Firefox doesn't need it for its sidebar |

The [privacy policy](PRIVACY.md) says what the extension reads and saves.

## Code

| Folder | What's there |
| --- | --- |
| `src/core/` | What the tools do, without any screens. It follows the same rules as the Mac app |
| `src/ui/` | The screens |
| `src/tools.ts` | The list of tools |
| `src/tool-worker.ts` | Runs the diff, regex, hash and text tools in the background |
| `src/panel.ts` | The side panel, or the sidebar in Firefox |
| `src/background.ts` | The icon and the right-click menu |
| `src/worker.ts` | Formats in the background, so the page doesn't freeze |
| `scripts/` | Builds the release downloads and their notes, and has Mozilla sign the Firefox one, and sends the Chrome one to its store |
| `store/` | The Chrome Web Store listing: its text and pictures |
| `static/` | The manifest, page, styles and icons |
| `test/` | Tests: `npm test` |
