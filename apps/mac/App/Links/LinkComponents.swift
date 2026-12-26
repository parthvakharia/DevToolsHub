import AppKit
import Links
import SwiftUI

/// An app's icon by bundle ID, with a fallback symbol when it isn't installed.
struct AppIcon: View {
    let links: LinkController
    let bundleID: String?
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let icon = bundleID.flatMap(links.appInfo)?.icon {
                Image(nsImage: icon.sized(size))
            } else if bundleID != nil {
                Image(systemName: "questionmark.app.dashed").foregroundStyle(.secondary)
            } else {
                Image(systemName: "rectangle.stack").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: size * 0.8))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension NSImage {
    /// A copy at this size. Menus and their buttons draw an image at its own size and can ignore
    /// `resizable()` and `frame()`, which stretches a full-size icon.
    func sized(_ side: CGFloat) -> NSImage {
        guard let copy = copy() as? NSImage else { return self }
        copy.size = NSSize(width: side, height: side)
        return copy
    }
}

/// The icon and name for where a link opens.
struct ActionLabel: View {
    let links: LinkController
    let action: RuleAction?

    var body: some View {
        HStack(spacing: 6) {
            switch action {
            case .open(let target):
                AppIcon(links: links, bundleID: target.bundleID, size: 18)
                Text(links.title(of: target))
                if links.appInfo(target.bundleID) == nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .help("This app isn’t installed. Links will show the picker instead.")
                }
            case .ask:
                Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                Text("Ask each time")
            case nil:
                Text("Choose…").foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }
}

/// Chooses a browser, a profile in it, any other app, or the picker.
struct ActionMenu: View {
    let links: LinkController
    @Binding var action: RuleAction?
    var allowsAsk = true

    var body: some View {
        Menu {
            ForEach(links.browsers) { browser in
                if browser.offersProfiles {
                    Menu {
                        ForEach(browser.profiles) { profile in
                            Button(profile.name) { pick(browser.bundleID, profile) }
                        }
                        Divider()
                        Button("Last Used Profile") { pick(browser.bundleID, nil) }
                    } label: {
                        Label { Text(browser.name) } icon: { Image(nsImage: menuIcon(browser.url)) }
                    }
                } else {
                    Button { pick(browser.bundleID, nil) } label: {
                        Label { Text(browser.name) } icon: { Image(nsImage: menuIcon(browser.url)) }
                    }
                }
            }
            Divider()
            Button("Other App…") { chooseApp() }
            if allowsAsk {
                Divider()
                Button("Ask Each Time", systemImage: "questionmark.circle") { action = .ask }
            }
        } label: {
            ActionLabel(links: links, action: action)
        }
        .fixedSize()
    }

    private func menuIcon(_ url: URL) -> NSImage {
        NSWorkspace.shared.icon(forFile: url.path).sized(16)
    }

    /// Keeps the background and private choices when switching browsers.
    private func pick(_ bundleID: String, _ profile: BrowserProfile?) {
        var target = BrowserTarget(bundleID: bundleID, profile: profile)
        if case .open(let old) = action {
            target.openInBackground = old.openInBackground
            target.privateWindow = old.privateWindow && BrowserFamily(bundleID: bundleID).supportsPrivateWindow
        }
        action = .open(target)
    }

    private func chooseApp() {
        guard let id = LinkPanels.chooseApp(prompt: "Choose") else { return }
        pick(id, nil)
    }
}

enum LinkPanels {
    /// Asks for an app in /Applications and returns its bundle ID.
    @MainActor
    static func chooseApp(prompt: String) -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        panel.prompt = prompt
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
}

/// Toggle buttons for ⌃ ⌥ ⇧ ⌘.
struct ModifierPicker: View {
    @Binding var modifiers: LinkModifiers

    var body: some View {
        HStack(spacing: 4) {
            ForEach(LinkModifiers.each, id: \.name) { modifier, symbol, name in
                Toggle(isOn: Binding(
                    get: { modifiers.contains(modifier) },
                    set: { if $0 { modifiers.insert(modifier) } else { modifiers.remove(modifier) } }
                )) {
                    Text(symbol).frame(minWidth: 18)
                }
                .toggleStyle(.button)
                .help(name)
                .accessibilityLabel(name)
            }
        }
    }
}

/// Where a link would go, and why. Used by "Try a link" and the recent list.
struct DecisionView: View {
    let links: LinkController
    let decision: LinkDecision

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary)
                ActionLabel(links: links, action: decision.action)
                    .font(.headline)
                Spacer()
                Group {
                    switch decision.reason {
                    case .rule(let rule): Text("Rule: \(links.displayName(rule))")
                    case .askModifiers: Text("Keys held")
                    case .fallback: Text("No rule matched")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            if decision.url != decision.original {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(decision.changes, id: \.self) { change in
                        Label(change, systemImage: "sparkles").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(decision.url.absoluteString)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
        }
    }
}
