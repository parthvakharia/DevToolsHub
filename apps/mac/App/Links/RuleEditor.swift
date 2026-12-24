import AppKit
import Links
import SwiftUI

/// The sheet for adding or changing a rule, with a live test at the bottom.
struct RuleEditor: View {
    let links: LinkController
    let isNew: Bool
    let save: (LinkRule) -> Void
    let delete: () -> Void
    @State private var draft: LinkRule
    @State private var testText = ""
    @State private var testSource: String?
    @State private var testKeys: LinkModifiers = []
    @Environment(\.dismiss) private var dismiss

    init(links: LinkController, rule: LinkRule, isNew: Bool,
         save: @escaping (LinkRule) -> Void, delete: @escaping () -> Void = {}) {
        self.links = links
        self.isNew = isNew
        self.save = save
        self.delete = delete
        _draft = State(initialValue: rule)
    }

    private var canSave: Bool {
        !draft.conditions.isEmpty && draft.conditions.allSatisfy { $0.problem == nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text(links.displayName(LinkRule(
                        match: draft.match, conditions: draft.conditions, action: draft.action))))
                }
                Section {
                    ForEach($draft.conditions) { $condition in
                        ConditionRow(links: links, condition: $condition) {
                            draft.conditions.removeAll { $0.id == condition.id }
                        }
                    }
                    Menu("Add Condition", systemImage: "plus") {
                        ForEach(LinkCondition.Kind.allCases, id: \.self) { kind in
                            Button(kind.title) { draft.conditions.append(LinkCondition(kind, kind.defaultValue)) }
                        }
                    }
                    .fixedSize()
                } header: {
                    HStack(spacing: 4) {
                        Text("Links that match")
                        Picker("Match", selection: $draft.match) {
                            Text("any").tag(LinkRule.Match.any)
                            Text("all").tag(LinkRule.Match.all)
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(draft.conditions.count < 2)
                        Text("of these conditions")
                    }
                }
                Section("Open in") {
                    LabeledContent("App") {
                        ActionMenu(links: links, action: Binding(get: { draft.action }, set: { draft.action = $0 ?? .ask }))
                    }
                    if case .open(let target) = draft.action {
                        Toggle("Open in the background", isOn: targetBinding(\.openInBackground, target))
                        if BrowserFamily(bundleID: target.bundleID).supportsPrivateWindow {
                            Toggle("Open in a private window", isOn: targetBinding(\.privateWindow, target))
                        }
                    }
                }
                testSection
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if !isNew {
                    Button("Delete Rule", role: .destructive) {
                        delete()
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Rule" : "Save") {
                    save(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding()
        }
        .frame(width: 560, height: 620)
    }

    private func targetBinding(_ key: WritableKeyPath<BrowserTarget, Bool>, _ target: BrowserTarget) -> Binding<Bool> {
        Binding(get: { target[keyPath: key] }, set: {
            var changed = target
            changed[keyPath: key] = $0
            draft.action = .open(changed)
        })
    }

    @ViewBuilder private var testSection: some View {
        Section {
            TextField("Link", text: $testText, prompt: Text("Paste a link to test this rule"))
            if draft.conditions.contains(where: { $0.kind == .sourceApp || $0.kind == .script }) {
                LabeledContent("Clicked in") {
                    Menu {
                        Button("Any App") { testSource = nil }
                        Divider()
                        ForEach(runningApps, id: \.self) { id in
                            Button(links.appInfo(id)?.name ?? id) { testSource = id }
                        }
                    } label: {
                        Text(testSource.flatMap { links.appInfo($0)?.name } ?? "Any App")
                    }
                    .fixedSize()
                }
            }
            if draft.conditions.contains(where: { $0.kind == .modifiers || $0.kind == .script }) {
                LabeledContent("Keys held") { ModifierPicker(modifiers: $testKeys) }
            }
            if let url = LinkController.parse(testText) {
                if testMatches(url) {
                    Label("Matches. This link would open in \(links.title(of: draft.action)).",
                          systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("Doesn’t match", systemImage: "xmark.circle").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Try it")
        }
    }

    private func testMatches(_ url: URL) -> Bool {
        var rule = draft
        rule.isEnabled = true
        let context = LinkContext(sourceBundleID: testSource, sourceName: testSource.flatMap { links.appInfo($0)?.name },
                                  modifiers: testKeys)
        // Rules see the link after clean-up, as they do for real clicks.
        let cleaned = LinkCleaner.clean(url, settings: links.settings).url
        return links.router.matches(rule, url: cleaned, context: context)
    }

    private var runningApps: [String] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
            .filter { $0 != LinkController.ownID }
    }
}

private struct ConditionRow: View {
    let links: LinkController
    @Binding var condition: LinkCondition
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Picker("Condition", selection: $condition.kind) {
                    ForEach(LinkCondition.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 190)
                .onChange(of: condition.kind) { old, new in
                    // The old value rarely makes sense for the new kind, except between the text ones.
                    if !(old.isText && new.isText) { condition.value = new.defaultValue }
                }
                editor
                Button(action: remove) {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove condition")
            }
            if let problem = condition.problem, !condition.value.isEmpty || condition.kind == .modifiers {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let help = condition.kind.help {
                Text(help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var editor: some View {
        switch condition.kind {
        case .domain, .contains, .startsWith, .wildcard, .regex:
            TextField("Value", text: $condition.value, prompt: Text(condition.kind.placeholder))
                .labelsHidden()
                .font(condition.kind == .regex ? .body.monospaced() : .body)
                .autocorrectionDisabled()
        case .sourceApp:
            Menu {
                ForEach(runningApps, id: \.self) { id in
                    Button(links.appInfo(id)?.name ?? id) { condition.value = id }
                }
                Divider()
                Button("Other App…") {
                    if let id = LinkPanels.chooseApp(prompt: "Choose") { condition.value = id }
                }
            } label: {
                if condition.value.isEmpty {
                    Text("Choose an app")
                } else {
                    HStack {
                        AppIcon(links: links, bundleID: condition.value, size: 16)
                        Text(links.appInfo(condition.value)?.name ?? condition.value)
                    }
                }
            }
            .fixedSize()
            Spacer()
        case .modifiers:
            ModifierPicker(modifiers: Binding(
                get: { LinkModifiers(rawValue: Int(condition.value) ?? 0) },
                set: { condition.value = String($0.rawValue) }))
            Spacer()
        case .script:
            TextEditor(text: $condition.value)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .frame(minHeight: 60)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.separator) }
        }
    }

    private var runningApps: [String] {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
            .filter { $0 != LinkController.ownID }
        return Array(Set(running)).sorted {
            (links.appInfo($0)?.name ?? $0).localizedStandardCompare(links.appInfo($1)?.name ?? $1) == .orderedAscending
        }
    }
}

extension LinkCondition.Kind {
    var isText: Bool { [.domain, .contains, .startsWith, .wildcard, .regex].contains(self) }

    var defaultValue: String {
        switch self {
        case .modifiers: String(LinkModifiers.shift.rawValue)
        case .script: #"url.hostname.endsWith(".dev")"#
        default: ""
        }
    }

    var placeholder: String {
        switch self {
        case .domain: "github.com, gitlab.com"
        case .contains: "zoom.us/j/"
        case .startsWith: "docs.google.com/spreadsheets"
        case .wildcard: "github.com/my-company/*"
        case .regex: #"\.(dev|staging)\.example\.com"#
        default: ""
        }
    }

    var help: String? {
        switch self {
        case .domain: "Subdomains count too: github.com also matches gist.github.com."
        case .wildcard: "* stands for any text. The scheme and www. are optional."
        case .sourceApp: "The app you clicked the link in."
        case .script:
            "Return true to match. You can use url.hostname, url.pathname, url.params.name, "
                + "app.bundleId, app.name and keys.shift, keys.option, keys.command and keys.control."
        default: nil
        }
    }
}
