# DevTools Hub for Mac

What the app does and how to install it is in the [main README](../../README.md). Run the commands below from this folder, `apps/mac`.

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

## Make a release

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
| `App/Spaces/` | The Spaces screen, the name overlay and the rename box |
| `App/CommandPalette/` | The command palette, its commands and the smart clipboard |
| `App/Tools/` | One file for each tool's screen |
| `Packages/DevToolsHubKit/Sources/Core/` | Shortcuts, permissions and the tool list |
| `Packages/DevToolsHubKit/Sources/Clipboard/` | Watching, storing and searching what you copy |
| `Packages/DevToolsHubKit/Sources/Windows/` | Finding, ordering, switching and moving other apps' windows |
| `Packages/DevToolsHubKit/Sources/Links/` | Link rules, clean-up and browser profiles, without any screens |
| `Packages/DevToolsHubKit/Sources/Awake/` | Keeping the Mac awake, its timers and the battery check |
| `Packages/DevToolsHubKit/Sources/Spaces/` | Reading the Spaces from macOS, their names and where the name appears |
| `Packages/DevToolsHubKit/Sources/DevTools/` | What the tools do, without any screens |
| `Scripts/` | Builds the release download and its notes |
| `Vendor/file-icons/` | Builds the bundled file icons. Only needed to update them |
| `Vendor/formatters/` | Builds the bundled Prettier file. Only needed to update it |
| `Packages/DevToolsHubKit/Tests/` | Tests: `swift test --package-path Packages/DevToolsHubKit` |
