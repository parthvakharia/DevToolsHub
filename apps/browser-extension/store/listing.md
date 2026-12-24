# Chrome Web Store listing

What to enter in the [Developer Dashboard](https://chrome.google.com/webstore/devconsole). Keep it up to date when the extension changes. Edge can install from this store too, so it doesn't need its own listing.

## Store listing

**Title and summary:** they come from the manifest.

**Description:**

```
14 developer tools beside any page, with nothing sent anywhere.

Click the icon on a JSON or XML page to format it, or right-click selected text to decode, convert or hash it. DevTools Hub opens in a panel next to the page, or in a full tab.

• Formatter: format JSON and XML, browse JSON as a tree and search it, even in files of 100 MB
• JWT: decode tokens, check signatures and sign new ones
• Base64 and URL: encode and decode
• Diff: compare two texts, with changed words marked
• Regex Tester: see matches and groups as you type
• Hash: MD5, SHA and HMAC for text and files
• Timestamp: convert Unix time and dates between time zones
• Cron: explain a schedule and list its next runs
• UUID and Password: generate secure random values
• Color: convert HEX, RGB and HSL, and check contrast
• Text: sort, remove duplicates and change case
• QR Code: make a code to copy or save

Private by design: everything runs on your computer. The extension's own rules block it from connecting to the internet. No account, ads or tracking.

Free and open source: https://github.com/brijeshbhakta30/DevToolsHub
```

**Category:** Developer Tools. **Language:** English.

**Store icon:** `static/icons/icon-128.png`. **Screenshots:** the pictures in this folder.

**Homepage:** https://github.com/brijeshbhakta30/DevToolsHub. **Support:** https://github.com/brijeshbhakta30/DevToolsHub/issues

## Privacy

**Single purpose:**

```
Developer tools that format, decode, convert and compare text on the user's own computer, such as JSON, JWT and Base64.
```

**Permission justifications:**

| Permission | Justification |
| --- | --- |
| `activeTab` | Reads the current page's JSON, XML or selected text, only when the user clicks the extension's icon or one of its right-click items. |
| `contextMenus` | Adds right-click items that open selected text in a tool, such as "Decode JWT". |
| `scripting` | Runs a small bundled function in the current page, after the user's click, to read its JSON or XML, or the selected text with its line breaks. |
| `sidePanel` | Shows the tools beside the page. |
| `storage` | Remembers whether to open as a panel or a tab, and passes the selected text to it in memory. |

**Remote code:** No, I am not using remote code.

**Data usage:** tick nothing, because no data leaves the user's computer. Then tick the certifications.

**Privacy policy:** https://github.com/brijeshbhakta30/DevToolsHub/blob/main/apps/browser-extension/PRIVACY.md

## Distribution

Free, in all regions. **Unlisted** hides it from search, and anyone with the link can install it. **Public** shows it to everyone. Both are reviewed the same way.
