<img src="App/Assets.xcassets/AppIcon.appiconset/icon-256.png" width="112" alt="DevTools Hub icon">

# DevTools Hub

A free, open-source menu bar app for macOS that brings everyday developer utilities together.

**Status:** early development. Developer tools, clipboard history, the window switcher, window management and Link Router are ready to try.

## Tools

- **UUID:** generate up to 1,000 at once, v4 or v7
- **Password:** secure random passwords with a strength estimate
- **Base64:** encode and decode text and files, including URL-safe
- **JWT:** decode, check signatures and create tokens with HS, RS, PS and ES algorithms
- **Formatter:** format JSON, HTML, CSS, XML, YAML and TOML; minify the first four; convert YAML and TOML to JSON. Browse JSON as a tree, even files of 100 MB, and search the input and result together
- **Diff:** compare text side by side or inline, with changed words highlighted, up to 10 MB on each side
- **Timestamp:** convert Unix time in seconds, milliseconds, microseconds or nanoseconds, ISO 8601 and RFC 2822 dates, shown in any time zone with the relative time, such as "in 3 hours"
- **Regex tester:** see matches and groups, named ones included, as you type, and preview a replace. Patterns that would run for ages stop after 3 seconds
- **Hash:** MD5, SHA-1, SHA-256, SHA-384 and SHA-512, and HMAC, for text and files of any size. Paste a checksum or open a `.sha256` file to check a download
- **URL:** encode and decode as one value, a whole URL or a form, and see a URL's parts and query parameters
- **Cron:** a schedule explained in words, with its next 10 runs in your time zone
- **Color:** convert HEX, RGB and HSL, check WCAG contrast, and pick any color on screen with the macOS magnifier, which needs no permission
- **Text:** change case (camelCase, snake_case, kebab-case and more), sort, reverse and dedupe lines, and count characters, words, lines and bytes
- **QR code:** made on your Mac, without the internet. A localhost URL is changed to your Mac's network address, so your phone can open your dev server
- **Clipboard history:** off until you turn it on. Press ⌥⌘V in any app to search and paste text, links, images and files
- **Window switcher:** off until you turn it on. Hold ⌥ and press Tab to switch between individual windows, including minimized ones and those on other desktops. Press ⌥` for the current app's windows only. While it's open, press S to search, or close, minimize, hide or quit without switching. Choose previews, icons or titles, and set exceptions for apps such as remote desktops
- **Window management:** off until you turn it on. Move and resize windows with the keyboard: halves, quarters, thirds, maximize, center, resize, restore and moving between displays. Most default shortcuts are the same as [Rectangle](https://github.com/rxhanson/Rectangle)'s, such as ⌃⌥← for the left half
- **Link Router:** make DevTools Hub your default browser, and each link you click opens in the browser and profile your rules choose. Match by domain, pattern, regex, the app you clicked in, keys held or JavaScript. It also removes tracking parameters and unwraps redirect links. Hold ⌥ while clicking to pick a browser
- **Ports:** see which process is listening on each port, such as 3000, open it in your browser, or stop it in one click
- **Command palette:** press ⌥⌘K anywhere and type. For example, `uuid` and Return copies a new UUID, `jwt` decodes the token you copied, and `awake` keeps your Mac awake. It also opens any tool
- **Smart clipboard:** copy a JWT, JSON, a URL, a Unix timestamp, a color, a cron schedule or Base64, and the menu bar menu and the palette offer to open it in the right tool. It looks at the clipboard only when you open them, and never at passwords that apps mark as private
- **Keep Awake:** stop your Mac from sleeping for 15 minutes to 8 hours, until a time, while an app such as Xcode is open, or until you turn it off. Choose whether the display stays on, and stop when the battery runs low. It uses the same macOS setting as `caffeinate`, so it needs no permissions

## Screenshots

**Window switcher:** hold ⌥ and press Tab

<img src="Docs/Screenshots/window-switcher.webp" alt="The window switcher, with a preview and title for each open window">

<table>
  <tr>
    <td width="50%" valign="top"><b>Diff</b><br><img src="Docs/Screenshots/diff.webp" alt="Two versions of a Swift file compared side by side"></td>
    <td width="50%" valign="top"><b>Formatter</b><br><img src="Docs/Screenshots/formatter.webp" alt="JSON formatted with 2-space indents"></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><b>JWT</b><br><img src="Docs/Screenshots/jwt.webp" alt="A decoded token with its header, payload and expiry"></td>
    <td width="50%" valign="top"><b>Base64</b><br><img src="Docs/Screenshots/base64.webp" alt="Text encoded as Base64"></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><b>UUID</b><br><img src="Docs/Screenshots/uuid.webp" alt="Ten generated v4 UUIDs"></td>
    <td width="50%" valign="top"><b>Password</b><br><img src="Docs/Screenshots/password.webp" alt="A generated password with its strength and options"></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><b>Clipboard history</b><br><img src="Docs/Screenshots/clipboard-history.webp" alt="Copied text and images with pin and delete buttons"></td>
    <td width="50%" valign="top"><b>Clipboard settings</b><br><img src="Docs/Screenshots/clipboard-settings.webp" alt="Limits on what is kept, and apps that are never recorded"></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><b>Window management</b><br><img src="Docs/Screenshots/window-management.webp" alt="Shortcuts for halves and quarters, each with a small drawing"></td>
    <td width="50%" valign="top"><b>Window switcher settings</b><br><img src="Docs/Screenshots/window-switcher-settings.webp" alt="Choices for which windows to show, and the keys to use"></td>
  </tr>
</table>

<table>
  <tr>
    <td width="50%" valign="top"><b>Clipboard pop-up: press ⌥⌘V in any app</b><br><img src="Docs/Screenshots/clipboard-popup.webp" alt="The clipboard pop-up, with search, recent items and a ⌘-number shortcut for each"></td>
    <td width="50%" valign="top"><b>Arrange Window, in the menu bar</b><br><img src="Docs/Screenshots/arrange-menu.webp" width="265" alt="A menu of window positions and their shortcuts"></td>
  </tr>
</table>

## Install

You need macOS 15 or later. The same download works on Apple silicon and Intel Macs.

1. Download the `.dmg` file from the [latest release](https://github.com/brijeshbhakta30/DevToolsHub/releases/latest).
2. macOS blocks the file because the app isn't notarized by Apple, which requires a paid membership. To allow it, open **Terminal** and run:
   ```sh
   xattr -d com.apple.quarantine ~/Downloads/DevToolsHub-*.dmg
   ```
   This removes the "downloaded from the internet" mark from this file only, so macOS won't check it. Only do this for a file you downloaded from this page.
3. Open the `.dmg` and drag **DevTools Hub** to **Applications**.
4. Open the app.

**Without Terminal:** open the `.dmg`, and when macOS blocks it, click **Done**, not **Move to Trash**. Go to **System Settings > Privacy & Security**, scroll down to the message about it, and click **Open Anyway**. You may need to do the same for the app the first time you open it.

If you'd rather not bypass the check, you can [build the app yourself](#build-it-yourself).

Look for the nut icon in the menu bar. Press ⌃⌥⌘D to show or hide the window.

To update, quit the app, then follow the same steps and replace the old version. To see if there is one, open **About** in the app and click **Check for Updates**. Updates aren't installed automatically yet.

### Check your download (optional)

Each release includes a `.sha256` file. Put it in the same folder as the `.dmg`, then run this there:

```sh
shasum -a 256 -c DevToolsHub-*.dmg.sha256
```

## Privacy

- The app goes online only when you click **Check for Updates**, which asks GitHub for the latest version number. It has no account, ads or tracking.
- The developer tools don't save what you type, including secrets and keys. If clipboard history is on, text you copy is saved there, except generated passwords and signed JWTs.
- **Clipboard history is off until you turn it on.** It's saved only on your Mac, in `~/Library/Application Support/DevToolsHub`, and left out of Time Machine. **It isn't encrypted by the app**, so consider turning on FileVault.
- History skips items that apps mark as passwords, and common password managers. Not every app marks them, so check before relying on it.
- Link Router saves its rules in `~/Library/Application Support/DevToolsHub/Links.json`. Its list of recent links is kept only in memory and is gone when the app quits.

| Permission | Why | Required? |
|---|---|---|
| Accessibility | Pastes from clipboard history for you, and finds, switches and moves windows | Only for the window switcher and window management. Without it, paste from history by pressing ⌘V yourself |
| Paste from other apps | Records what you copy, if macOS asks | Only for clipboard history |
| Screen Recording | Shows window previews in the switcher. They're kept in memory only, never saved | No. Without it, you see app icons |

## Uninstall

1. Turn off **Open at login** in the app's settings if you turned it on, then quit the app.
2. Delete it from **Applications**.
3. If you use Link Router, click **Turn Off** on its screen first, or choose another default browser in **System Settings > Desktop & Dock**.
4. To delete your clipboard history and link rules too, delete `~/Library/Application Support/DevToolsHub`.

## Planned

- **Snapping** windows by dragging them to the edge of the screen
- **Automatic updates**

## Build it yourself

You need macOS 15 or later and a recent version of Xcode. Open `DevToolsHub.xcodeproj` and press ⌘R, or:

```sh
xcodebuild -project DevToolsHub.xcodeproj -scheme DevToolsHub -derivedDataPath build build
open build/Build/Products/Debug/DevToolsHub.app
```

### Keep permissions between builds

By default, macOS forgets the app's permissions each time you rebuild. To avoid that, create a self-signed code-signing certificate (Keychain Access > Certificate Assistant > Create a Certificate, type **Code Signing**), then put its name in `Config/Local.xcconfig`:

```
CODE_SIGN_IDENTITY = Your Certificate Name
```

Git ignores this file.

### Commit messages

Commits follow [Conventional Commits](https://www.conventionalcommits.org), such as `feat: add tabs` or `fix(clipboard): keep line breaks`. Run `npm install` once to turn on the check. It also adds an emoji for you, so don't type one.

### Website

The website is `website/index.html`, a single page with no build step. Open it in a browser to preview it. Pushing a change to it on `main` publishes it to GitHub Pages. In the repository's **Settings > Pages**, set **Source** to **GitHub Actions** once to turn this on.

### Make a release

1. Merge everything into `main` and push it.
2. Tag the version and push the tag:
   ```sh
   git tag v0.1.0
   git push origin v0.1.0
   ```
3. GitHub tests, builds and signs the app, then creates a draft release with notes from the commit messages.
4. Try the draft's download, then publish it.

To build a DMG on your own Mac, run `Scripts/build-release.sh 0.1.0`. It needs the release certificate. Put `SIGN_IDENTITY=-` in front to make a test build without one.

## Code layout

| Folder | What it holds |
|---|---|
| `App/` | Windows, menus and screens |
| `App/Clipboard/` | The clipboard pop-up, its screen and settings |
| `App/LargeText/` | Fast views for very large text and JSON trees |
| `App/Switcher/` | The window switcher pop-up, its screen and settings |
| `App/WindowManagement/` | Window management's shortcuts, screen and settings |
| `App/Links/` | Link Router's screen, rule editor and browser picker |
| `App/KeepAwake/` | Keep Awake's screen |
| `App/CommandPalette/` | The command palette, its commands and the smart clipboard |
| `App/Tools/` | One file for each tool's screen |
| `Packages/DevToolsHubKit/Sources/Core/` | Shortcuts, permissions and the tool list |
| `Packages/DevToolsHubKit/Sources/Clipboard/` | Watching, storing and searching what you copy |
| `Packages/DevToolsHubKit/Sources/Windows/` | Finding, ordering, switching and moving other apps' windows |
| `Packages/DevToolsHubKit/Sources/Links/` | Link rules, clean-up and browser profiles, without any screens |
| `Packages/DevToolsHubKit/Sources/Awake/` | Keeping the Mac awake, its timers and the battery check |
| `Packages/DevToolsHubKit/Sources/DevTools/` | What the tools do, without any screens |
| `Scripts/` | Builds the release download and its notes |
| `Docs/Screenshots/` | Pictures used in this README |
| `website/` | The project website, served by GitHub Pages. One HTML file with no build step |
| `Design/` | The app icon and the script that exports it |
| `Vendor/file-icons/` | Builds the bundled file icons. Only needed to update them |
| `Vendor/formatters/` | Builds the bundled Prettier file. Only needed to update it |
| `Packages/DevToolsHubKit/Tests/` | Tests: `swift test --package-path Packages/DevToolsHubKit` |

## License

[MIT](LICENSE). Bundled packages and their licenses are listed in [ThirdPartyNotices.txt](Packages/DevToolsHubKit/Sources/DevTools/Resources/ThirdPartyNotices.txt) and [FileIconsLicense.txt](Packages/DevToolsHubKit/Sources/Clipboard/Resources/FileIconsLicense.txt).
