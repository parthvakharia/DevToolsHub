import AppKit
import Links
import SwiftUI
import UniformTypeIdentifiers

/// The Link Router screen.
struct LinksView: View {
    @Bindable var links: LinkController
    @State private var testText = ""
    @State private var editing: EditingRule?
    @State private var fileError: String?

    struct EditingRule: Identifiable {
        let rule: LinkRule
        let isNew: Bool
        var id: UUID { rule.id }
    }

    var body: some View {
        Form {
            statusSection
            BlockedProfilesSection(links: links)
            trySection
            rulesSection
            cleanupSection
            pickerSection
            recentSection
        }
        .formStyle(.grouped)
        .navigationTitle("Link Router")
        .toolbar { toolbar }
        .sheet(item: $editing) { item in
            RuleEditor(links: links, rule: item.rule, isNew: item.isNew, save: { save($0) }, delete: {
                links.settings.rules.removeAll { $0.id == item.rule.id }
            })
        }
        .alert("Couldn’t use that file", isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
            Button("OK") {}
        } message: {
            Text(fileError ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            links.refresh()
        }
        .onAppear { links.refresh() }
    }

    // MARK: Status

    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: links.isDefaultBrowser ? "checkmark.circle.fill" : "arrow.triangle.branch")
                    .font(.system(size: 28))
                    .foregroundStyle(links.isDefaultBrowser ? .green : .accentColor)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(links.isDefaultBrowser ? "Links open through DevTools Hub" : "Send links to the right browser")
                        .font(.headline)
                    Text(links.isDefaultBrowser
                        ? "Links you click in any app follow the rules below."
                        : "Make DevTools Hub your default browser, and it will pass each link on using your rules. "
                            + "macOS asks you to confirm.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if links.isDefaultBrowser {
                    Button("Turn Off") { Task { await links.stopBeingDefaultBrowser() } }
                        .help("Make the browser below your default again")
                } else {
                    Button("Make Default Browser") { Task { await links.becomeDefaultBrowser() } }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(.vertical, 4)
            LabeledContent("When no rule matches, open in") {
                ActionMenu(links: links, action: Binding(
                    get: { links.settings.fallback.map(RuleAction.open) },
                    set: { if case .open(let target) = $0 { links.settings.fallback = target } }
                ), allowsAsk: false)
            }
            if let message = links.errorMessage {
                ErrorLabel(message)
            }
        }
    }

    // MARK: Try a link

    private var trySection: some View {
        Section {
            HStack {
                TextField("Link", text: $testText, prompt: Text("Paste a link to see where it would open"))
                    .labelsHidden()
                    .autocorrectionDisabled()
                Button("Paste", systemImage: "doc.on.clipboard") {
                    if let text = NSPasteboard.general.string(forType: .string) { testText = text }
                }
                    .labelStyle(.iconOnly)
                    .help("Paste")
            }
            if let url = LinkController.parse(testText) {
                let decision = links.router.route(url, context: LinkContext(), settings: links.settings)
                HStack(alignment: .top) {
                    DecisionView(links: links, decision: decision)
                    Button("Open") { open(decision) }
                        .disabled(decision.action == nil)
                }
            } else if !testText.isEmpty {
                Text("That doesn’t look like a link.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Try a link")
        }
    }

    private func open(_ decision: LinkDecision) {
        switch decision.action {
        case .open(let target): if !links.open(decision.url, with: target) { links.presentPicker(decision.url, LinkContext()) }
        case .ask: links.presentPicker(decision.url, LinkContext())
        case nil: break
        }
    }

    // MARK: Rules

    private var rulesSection: some View {
        Section {
            if links.settings.rules.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("No rules yet, so every link opens in \(links.title(of: links.settings.fallback.map(RuleAction.open))). "
                        + "Start from an example:")
                        .foregroundStyle(.secondary)
                    HStack {
                        ForEach(RuleTemplate.all) { template in
                            Button(template.title, systemImage: template.symbol) {
                                editing = EditingRule(rule: template.make(links), isNew: true)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            ForEach(Array(links.settings.rules.enumerated()), id: \.element.id) { index, rule in
                ruleRow(rule, index: index)
            }
        } header: {
            HStack {
                Text("Rules")
                Spacer()
                Button("Add Rule", systemImage: "plus") {
                    editing = EditingRule(rule: LinkRule(
                        conditions: [LinkCondition(.domain, "")],
                        action: links.settings.fallback.map(RuleAction.open) ?? .ask), isNew: true)
                }
                .labelStyle(.titleAndIcon)
            }
        } footer: {
            if links.settings.rules.count > 1 {
                Text("Rules are checked from the top, and the first match wins. Drag to change the order.")
            }
        }
    }

    private func ruleRow(_ rule: LinkRule, index: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Group {
                if case .open(let target) = rule.action {
                    AppIcon(links: links, bundleID: target.bundleID, size: 26)
                } else {
                    Image(systemName: "questionmark.circle").font(.title2).foregroundStyle(.secondary).frame(width: 26)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(links.displayName(rule)).lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: "arrow.right")
                    Text(links.title(of: rule.action))
                    if case .open(let target) = rule.action, target.openInBackground { Text("· in background") }
                    if rule.conditions.contains(where: { $0.problem != nil }) {
                        Label("Needs fixing", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer()
            Toggle("On", isOn: Binding(
                get: { rule.isEnabled },
                set: { on in update(rule.id) { $0.isEnabled = on } }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityLabel("Use rule \(links.displayName(rule))")
        }
        .opacity(rule.isEnabled ? 1 : 0.55)
        .contentShape(.rect)
        .onTapGesture { editing = EditingRule(rule: rule, isNew: false) }
        .accessibilityAction(named: "Edit") { editing = EditingRule(rule: rule, isNew: false) }
        .draggable(rule.id.uuidString) {
            Label(links.displayName(rule), systemImage: "arrow.triangle.branch").padding(6)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
            move(id, to: index)
            return true
        }
        .contextMenu {
            Button("Edit…") { editing = EditingRule(rule: rule, isNew: false) }
            Button("Duplicate") {
                var copy = rule
                copy.id = UUID()
                copy.name = rule.name.isEmpty ? "" : rule.name + " copy"
                links.settings.rules.insert(copy, at: index + 1)
            }
            Divider()
            Button("Move Up") { move(rule.id, to: index - 1) }.disabled(index == 0)
            Button("Move Down") { move(rule.id, to: index + 1) }.disabled(index == links.settings.rules.count - 1)
            Divider()
            Button("Delete", role: .destructive) { links.settings.rules.removeAll { $0.id == rule.id } }
        }
    }

    private func update(_ id: UUID, _ change: (inout LinkRule) -> Void) {
        guard let index = links.settings.rules.firstIndex(where: { $0.id == id }) else { return }
        change(&links.settings.rules[index])
    }

    private func move(_ id: UUID, to destination: Int) {
        var rules = links.settings.rules
        guard let from = rules.firstIndex(where: { $0.id == id }), rules.indices.contains(destination) else { return }
        rules.insert(rules.remove(at: from), at: destination)
        withAnimation { links.settings.rules = rules }
    }

    private func save(_ rule: LinkRule) {
        if let index = links.settings.rules.firstIndex(where: { $0.id == rule.id }) {
            links.settings.rules[index] = rule
        } else {
            links.settings.rules.insert(rule, at: 0)
        }
    }

    // MARK: Clean-up

    private var cleanupSection: some View {
        Section {
            Toggle(isOn: $links.settings.removesTracking) {
                Text("Remove tracking")
                Text("Takes utm_source, fbclid, gclid and similar out of links.")
            }
            Toggle(isOn: $links.settings.unwrapsRedirects) {
                Text("Unwrap redirect links")
                Text("Opens the real link inside Outlook Safe Links, Google, Slack, Facebook and LinkedIn redirects.")
            }
            Toggle(isOn: $links.settings.upgradesToHTTPS) {
                Text("Upgrade to HTTPS")
                Text("Except for localhost, .local and .test sites.")
            }
            ForEach($links.settings.rewrites) { $rewrite in
                RewriteRow(rewrite: $rewrite) { links.settings.rewrites.removeAll { $0.id == rewrite.id } }
            }
            Button("Add Rewrite", systemImage: "plus") {
                links.settings.rewrites.append(RewriteRule(kind: .domain, find: "", replace: ""))
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Clean up links")
        } footer: {
            Text("These run before the rules, so rules see the cleaned link.")
        }
    }

    // MARK: Picker

    private var pickerSection: some View {
        Section {
            LabeledContent {
                ModifierPicker(modifiers: $links.settings.askModifiers)
            } label: {
                Text("Choose a browser when holding")
                Text(links.settings.askModifiers.isEmpty
                    ? "Off. Choose one or more keys to turn it on."
                    : "Hold \(links.settings.askModifiers.names) while clicking a link to pick where it opens.")
            }
        } header: {
            Text("Browser picker")
        } footer: {
            Text("The picker also appears for rules set to Ask Each Time, and when a rule’s app is missing. "
                + "Press 1–9 to choose, and ⌘R to always open that site there.")
        }
    }

    // MARK: Recent

    private var recentSection: some View {
        Section {
            Toggle(isOn: $links.settings.keepsRecent) {
                Text("Keep a list of recent links")
                Text("Only in memory, until DevTools Hub quits. Right-click a link to make a rule from it.")
            }
            ForEach(links.recent.prefix(20)) { item in
                RecentRow(links: links, item: item, makeRule: { editing = EditingRule(rule: rule(for: item), isNew: true) })
            }
        } header: {
            HStack {
                Text("Recent links")
                Spacer()
                if !links.recent.isEmpty {
                    Button("Clear") { links.clearRecent() }.buttonStyle(.borderless)
                }
            }
        }
    }

    private func rule(for item: RecentLink) -> LinkRule {
        let domain = item.url.host().flatMap(LinkCondition.normalizedDomainForRule) ?? ""
        return LinkRule(conditions: [LinkCondition(.domain, domain)],
                        action: item.target.map(RuleAction.open) ?? .ask)
    }

    // MARK: Import and export

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Menu("More", systemImage: "ellipsis.circle") {
                Button("Export Settings…") { exportSettings() }
                Button("Import Settings…") { importSettings() }
                Divider()
                Button("Show Settings File in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([LinkController.fileURL])
                }
                Button("Find Browsers Again") { links.refresh() }
            }
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Link Router.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try links.export(to: url) } catch { fileError = error.localizedDescription }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "Import"
        panel.message = "Importing replaces your current rules and settings."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try links.importSettings(from: url) } catch {
            fileError = "This file doesn’t contain Link Router settings."
        }
    }
}

private struct RewriteRow: View {
    @Binding var rewrite: RewriteRule
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle("On", isOn: $rewrite.isEnabled).labelsHidden().toggleStyle(.checkbox)
                Picker("Kind", selection: $rewrite.kind) {
                    ForEach(RewriteRule.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                TextField("Find", text: $rewrite.find,
                          prompt: Text(rewrite.kind == .domain ? "x.com" : #"^https://old\.site/(.*)"#))
                    .labelsHidden()
                    .font(rewrite.kind == .regex ? .body.monospaced() : .body)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                TextField("Replace", text: $rewrite.replace,
                          prompt: Text(rewrite.kind == .domain ? "xcancel.com" : "https://new.site/$1"))
                    .labelsHidden()
                    .font(rewrite.kind == .regex ? .body.monospaced() : .body)
                Button(action: remove) { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove rewrite")
            }
            .autocorrectionDisabled()
            if rewrite.kind == .regex, !rewrite.find.isEmpty,
               (try? NSRegularExpression(pattern: rewrite.find)) == nil {
                Label("This isn’t a valid regular expression.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

private struct RecentRow: View {
    let links: LinkController
    let item: RecentLink
    let makeRule: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(links: links, bundleID: item.sourceBundleID, size: 20)
                .help(item.sourceName.map { "Clicked in \($0)" } ?? "Unknown app")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.url.host() ?? item.url.absoluteString).lineLimit(1)
                Text(item.url.absoluteString).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    if let target = item.target {
                        AppIcon(links: links, bundleID: target.bundleID, size: 14)
                        Text(links.title(of: target))
                    }
                }
                .font(.caption)
                HStack(spacing: 4) {
                    if let rule = item.ruleName { Text(rule) }
                    Text(item.date, format: .relative(presentation: .named))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .help(item.changes.joined(separator: "\n"))
        .contextMenu {
            Button("Make a Rule for \(item.url.host()?.replacingOccurrences(of: "www.", with: "") ?? "This Site")…",
                   action: makeRule)
            Button("Open Again") {
                links.handle(item.url, source: nil, modifiers: [])
            }
            Button("Copy Link") { copy(item.url.absoluteString) }
        }
    }
}

/// Starting points for the first rule.
private struct RuleTemplate: Identifiable {
    let title: String
    let symbol: String
    let make: @MainActor (LinkController) -> LinkRule
    var id: String { title }

    static let all = [
        RuleTemplate(title: "Sites in another browser", symbol: "globe") { links in
            LinkRule(name: "Work sites", conditions: [LinkCondition(.domain, "github.com, atlassian.net, figma.com")],
                     action: secondBrowser(links))
        },
        RuleTemplate(title: "Links from an app", symbol: "app.badge") { links in
            LinkRule(name: "From Slack", conditions: [LinkCondition(.sourceApp, "com.tinyspeck.slackmacgap")],
                     action: secondBrowser(links))
        },
        RuleTemplate(title: "Meeting links in their app", symbol: "video") { links in
            let zoom = links.appInfo("us.zoom.xos") != nil
            return LinkRule(name: "Zoom meetings", conditions: [LinkCondition(.wildcard, "*zoom.us/j/*")],
                            action: zoom ? .open(BrowserTarget(bundleID: "us.zoom.xos")) : secondBrowser(links))
        },
    ]

    /// A browser that isn't the fallback, so the example does something visible.
    @MainActor
    static func secondBrowser(_ links: LinkController) -> RuleAction {
        let other = links.browsers.first { $0.bundleID != links.settings.fallback?.bundleID }
        return other.map { .open(BrowserTarget(bundleID: $0.bundleID, profile: $0.profiles.first)) } ?? .ask
    }
}
