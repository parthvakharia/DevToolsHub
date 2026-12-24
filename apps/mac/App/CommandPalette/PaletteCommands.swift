import AppKit
import Awake
import Carbon.HIToolbox
import Clipboard
import Core
import DevTools
import Windows

/// What the app can do from outside its window: the palette and the menu bar item.
@MainActor
struct PaletteActions {
    let showTool: (String) -> Void
    let showClipboardHistory: () -> Void
    let showSettings: () -> Void
    let renameSpace: () -> Void
}

extension AppModel {
    static let commandPalette = HotkeyAction(
        id: "commandPalette", title: "Show the command palette",
        defaultCombo: KeyCombo(keyCode: kVK_ANSI_K, modifiers: optionKey | cmdKey))

    /// The clipboard's text, if it has some and it isn't huge. Read only when you open the palette or menu.
    static func clipboardText(limit: Int = ClipboardDetector.sizeLimit) -> String? {
        let pasteboard = NSPasteboard.general
        // Passwords that apps mark as private are never read or shown, and content still on a nearby
        // iPhone isn't fetched, since that can take a while.
        guard !PasteboardReader.isPrivateOrRemote(pasteboard) else { return nil }
        guard let data = pasteboard.data(forType: .string), data.count <= limit else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// What is on the clipboard, best match first.
    static func clipboardDetections() -> [ClipboardDetection] {
        guard let text = clipboardText() else { return [] }
        return ClipboardDetector.detect(text)
    }

    /// Puts the text in the right tool and selects it. The caller shows the window.
    func open(_ detection: ClipboardDetection) {
        let text = detection.text
        switch detection.kind {
        case .jwt:
            jwt.mode = .decode
            jwt.token = text
        case .json:
            formatter.language = .json
            formatter.input = text
        case .url, .encodedURL:
            url.mode = detection.kind == .url ? .fullURL : .component
            url.direction = .decode
            url.input = text
        case .timestamp: timestamp.input = text
        case .color: color.input = text
        case .cron: cron.expression = text
        case .base64:
            base64.clearFile()
            base64.mode = .decode
            base64.input = text
        }
        selection = .tool(detection.toolID)
    }

    func paletteCommands(_ actions: PaletteActions) -> [PaletteCommand] {
        var commands: [PaletteCommand] = []

        for detection in Self.clipboardDetections() {
            let tool = Tool.all.first { $0.id == detection.toolID }
            commands.append(PaletteCommand(
                id: "clip.\(detection.kind.rawValue)", title: "Open Copied \(detection.title) in \(tool?.name ?? "Tool")",
                subtitle: detection.detail, symbol: tool?.symbol ?? "doc.on.clipboard",
                keywords: ["clipboard", "paste", detection.title, tool?.name ?? ""] + (tool?.keywords ?? []),
                isSuggestion: true
            ) { [weak self] in
                self?.open(detection)
                actions.showTool(detection.toolID)
            })
        }

        commands += [
            PaletteCommand(id: "copy.uuid", title: "Copy New UUID", subtitle: "Version 4, random", symbol: "number",
                           keywords: ["uuid", "guid", "id", "generate"]) {
                var generator = UUIDGenerator()
                generator.version = .v4
                Self.copyAndConfirm(generator.generate().first ?? "", "UUID copied")
            },
            PaletteCommand(id: "copy.uuid7", title: "Copy New UUID v7", subtitle: "Sorts by time, good for database keys",
                           symbol: "number", keywords: ["uuid", "guid", "v7", "id", "generate"]) {
                var generator = UUIDGenerator()
                generator.version = .v7
                Self.copyAndConfirm(generator.generate().first ?? "", "UUID v7 copied")
            },
            PaletteCommand(id: "copy.password", title: "Copy New Password", subtitle: "20 characters, kept out of clipboard history",
                           symbol: "lock", keywords: ["password", "secret", "random", "generate"]) {
                guard let password = PasswordGenerator().generate() else { return NSSound.beep() }
                copy(password, isSecret: true)
                Toast.show("Password copied")
            },
            PaletteCommand(id: "copy.unix", title: "Copy Unix Timestamp", subtitle: "Seconds since 1970, now",
                           symbol: "clock", keywords: ["unix", "epoch", "time", "now", "timestamp"]) {
                Self.copyAndConfirm(String(Int(Date().timeIntervalSince1970)), "Timestamp copied")
            },
            PaletteCommand(id: "copy.unixms", title: "Copy Unix Timestamp in Milliseconds", subtitle: "As JavaScript’s Date.now()",
                           symbol: "clock", keywords: ["unix", "epoch", "ms", "millis", "now", "timestamp"]) {
                Self.copyAndConfirm(String(Int64(Date().timeIntervalSince1970 * 1000)), "Timestamp copied")
            },
            PaletteCommand(id: "copy.iso", title: "Copy Current Time as ISO 8601", subtitle: "In UTC",
                           symbol: "clock", keywords: ["iso", "date", "now", "utc", "time"]) {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                Self.copyAndConfirm(formatter.string(from: Date()), "Time copied")
            },
        ]

        // Commands that work on what is on the clipboard.
        commands += [
            PaletteCommand(id: "clip.jwt.decode", title: "Decode JWT from Clipboard", symbol: "key.horizontal",
                           keywords: ["jwt", "token", "decode", "clipboard"]) { [weak self] in
                guard let self, let text = Self.clipboardText() else { return NSSound.beep() }
                jwt.mode = .decode
                jwt.token = text.trimmingCharacters(in: .whitespacesAndNewlines)
                actions.showTool("jwt")
            },
            PaletteCommand(id: "clip.format", title: "Format Clipboard", subtitle: "JSON, XML, HTML, CSS, YAML or TOML",
                           symbol: "curlybraces", keywords: ["json", "format", "pretty", "beautify", "clipboard"]) { [weak self] in
                guard let self, let text = Self.clipboardText(limit: 50_000_000) else { return NSSound.beep() }
                if let language = FormatLanguage.detect(text) { formatter.language = language }
                formatter.input = text
                actions.showTool("formatter")
            },
            PaletteCommand(id: "clip.base64.decode", title: "Decode Base64 from Clipboard", symbol: "arrow.left.arrow.right",
                           keywords: ["base64", "b64", "decode", "clipboard"]) { [weak self] in
                guard let self, let text = Self.clipboardText(limit: 50_000_000) else { return NSSound.beep() }
                base64.clearFile()
                base64.mode = .decode
                base64.input = text
                actions.showTool("base64")
            },
            PaletteCommand(id: "clip.url.decode", title: "URL-Decode Clipboard", subtitle: "Copies the decoded text",
                           symbol: "link", keywords: ["url", "decode", "percent", "unescape", "clipboard"]) {
                guard let text = Self.clipboardText(), let decoded = try? URLCoder.decode(text, mode: .component),
                      decoded != text else {
                    return Toast.show("The clipboard has nothing to URL-decode", isProblem: true)
                }
                Self.copyAndConfirm(decoded, "Decoded text copied")
            },
            PaletteCommand(id: "clip.url.encode", title: "URL-Encode Clipboard", subtitle: "Copies it encoded as one value",
                           symbol: "link", keywords: ["url", "encode", "percent", "escape", "clipboard"]) {
                guard let text = Self.clipboardText() else { return NSSound.beep() }
                Self.copyAndConfirm(URLCoder.encode(text, mode: .component), "Encoded text copied")
            },
            PaletteCommand(id: "clip.sha256", title: "Copy SHA-256 of Clipboard", symbol: "number.square",
                           keywords: ["sha", "sha256", "hash", "checksum", "clipboard"]) {
                guard let text = Self.clipboardText(limit: 50_000_000) else { return NSSound.beep() }
                Self.copyAndConfirm(HashCalculator.hex(HashCalculator.digest(Data(text.utf8), .sha256)), "SHA-256 copied")
            },
        ]
        for textCase in [TextCase.camel, .snake, .kebab, .pascal, .screamingSnake] {
            commands.append(PaletteCommand(
                id: "clip.case.\(textCase.id)", title: "Convert Clipboard to \(textCase.rawValue)", symbol: "textformat",
                keywords: ["case", "convert", "clipboard", textCase.rawValue]
            ) {
                guard let text = Self.clipboardText(limit: 1_000_000) else { return NSSound.beep() }
                Self.copyAndConfirm(textCase.apply(text), "Copied as \(textCase.rawValue)")
            })
        }

        // Keep Awake.
        if keepAwake.isOn {
            commands.append(PaletteCommand(id: "awake.off", title: "Turn Keep Awake Off", symbol: "cup.and.saucer",
                                           keywords: ["awake", "sleep", "caffeinate", "stop"]) { [weak self] in
                self?.keepAwake.stop()
                Toast.show("Keep Awake is off")
            })
        }
        for limit in AwakeLimit.presets {
            let title = limit == .indefinitely ? "Keep Awake Indefinitely" : "Keep Awake for \(limit.title)"
            commands.append(PaletteCommand(id: "awake.\(limit.presetKey)", title: title, symbol: "cup.and.saucer",
                                           keywords: ["awake", "sleep", "caffeinate", "amphetamine", "coffee"]) { [weak self] in
                self?.keepAwake.start(limit)
                Toast.show(limit == .indefinitely ? "Keeping your Mac awake" : "Keeping your Mac awake for \(limit.title)")
            })
        }

        if spaces.isAvailable, let space = spaces.refresh(announces: false) ?? spaces.current {
            commands.append(PaletteCommand(id: "space.rename", title: "Rename This Space",
                                           subtitle: "Now called \(spaces.name(for: space))", symbol: "rectangle.3.group",
                                           keywords: ["space", "desktop", "rename", "name"]) { actions.renameSpace() })
            commands.append(PaletteCommand(id: "space.show", title: "Show Space Name", subtitle: spaces.name(for: space),
                                           symbol: "rectangle.3.group", keywords: ["space", "desktop", "name", "where"]) { [weak self] in
                self?.showSpaceName()
            })
        }
        if clipboard.isEnabled {
            commands.append(PaletteCommand(id: "clipboard.history", title: "Show Clipboard History", symbol: "doc.on.clipboard",
                                           keywords: ["clipboard", "history", "paste"]) { actions.showClipboardHistory() })
        }
        if windowManagement.isEnabled {
            for action in WindowAction.allCases {
                commands.append(PaletteCommand(id: "window.\(action.hotkey.id)", title: "Window: \(action.title)",
                                               symbol: "rectangle.split.2x1", keywords: ["window", "arrange", "move", "resize"]) { [weak self] in
                    self?.windowManagement.perform(action)
                })
            }
        }

        for tool in Tool.all {
            commands.append(PaletteCommand(id: "open.\(tool.id)", title: "Open \(tool.name)", subtitle: tool.summary,
                                           symbol: tool.symbol, keywords: tool.keywords) { actions.showTool(tool.id) })
        }
        commands.append(PaletteCommand(id: "settings", title: "Open Settings", symbol: "gearshape",
                                       keywords: ["preferences", "settings", "shortcuts"]) { actions.showSettings() })
        return commands
    }

    private static func copyAndConfirm(_ text: String, _ confirmation: String) {
        guard !text.isEmpty else { return NSSound.beep() }
        copy(text)
        Toast.show(confirmation)
    }
}

/// A short message near the top of the screen that fades on its own, like the volume display.
@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var hide: Task<Void, Never>?

    static func show(_ message: String, isProblem: Bool = false) {
        hide?.cancel()
        panel?.close()
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.textColor = .labelColor
        let icon = NSImageView(image: NSImage(
            systemSymbolName: isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
            accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = isProblem ? .systemOrange : .systemGreen
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 18, bottom: 12, right: 18)
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        let size = stack.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = effect
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.maxY - size.height - 80))
        }
        panel.orderFrontRegardless()
        NSAccessibility.post(element: label, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        self.panel = panel
        hide = Task {
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 0 }
            guard !Task.isCancelled else { return }
            panel.close()
            if Self.panel === panel { Self.panel = nil }
        }
    }
}
