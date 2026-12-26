import AppKit
import Clipboard
import Core
import SwiftUI

/// Clipboard history in the main window.
struct ClipboardView: View {
    private enum Tab: String, CaseIterable { case history = "History", settings = "Settings" }

    @Bindable var controller: ClipboardController
    let hotkeys: HotkeyCenter
    @State private var tab = Tab.history
    @State private var query = ""
    @State private var isConfirmingClear = false

    var body: some View {
        Group {
            if controller.isEnabled || !controller.history.items.isEmpty {
                VStack(spacing: 0) {
                    Picker("View", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .padding(.top)
                    if controller.monitor.status == .needsPermission { permissionNotice }
                    switch tab {
                    case .history: history
                    case .settings: settings
                    }
                }
            } else {
                intro
            }
        }
        .navigationTitle("Clipboard History")
        .confirmationDialog("Clear clipboard history?", isPresented: $isConfirmingClear) {
            Button("Clear All but Pinned", role: .destructive) { controller.history.clear(includingPinned: false) }
            Button("Clear Everything", role: .destructive) { controller.history.clear(includingPinned: true) }
        } message: {
            Text("This can’t be undone.")
        }
    }

    private var shortcut: String { hotkeys.combos[AppModel.clipboardHistory.id]?.displayString ?? "your shortcut" }

    private var intro: some View {
        ContentUnavailableView {
            Label("Clipboard History", systemImage: "doc.on.clipboard")
        } description: {
            Text("Keep what you copy and paste it again with \(shortcut).")
            Text("History is saved on this Mac only, and isn’t encrypted by DevTools Hub. "
                + "Items that apps mark as passwords are skipped, but not every app marks them.")
        } actions: {
            Button("Turn On") { controller.isEnabled = true }.buttonStyle(.borderedProminent)
        }
    }

    private var permissionNotice: some View {
        HStack {
            ErrorLabel("Recording is paused. In System Settings, allow DevTools Hub to paste from other apps.")
            Spacer()
            Button("Open Settings") { controller.openPasteboardSettings() }
        }
        .padding([.horizontal, .top])
    }

    @ViewBuilder private var history: some View {
        let items = controller.history.search(query)
        HStack {
            TextField("Search", text: $query).textFieldStyle(.roundedBorder)
            Button("Clear…") { isConfirmingClear = true }.disabled(controller.history.items.isEmpty)
        }
        .padding()
        if items.isEmpty {
            ContentUnavailableView(
                query.isEmpty ? "Nothing copied yet" : "No matches", systemImage: "doc.on.clipboard",
                description: Text(query.isEmpty ? "Copy something, then press \(shortcut) in any app." : ""))
        } else {
            List(items) { item in
                HStack {
                    ClipRow(item: item, controller: controller)
                    Button("Copy", systemImage: "doc.on.doc") { controller.copy(item) }
                    Button(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin") {
                        controller.history.togglePin(item)
                    }
                    Button("Delete", systemImage: "trash") { controller.history.delete(item) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
        }
    }

    private var settings: some View {
        Form {
            Section {
                Toggle("Record what I copy", isOn: $controller.isEnabled)
                LoginToggle(title: "Open DevTools Hub at login")
                Picker("Keep up to", selection: $controller.limits.maxItems) {
                    ForEach([50, 200, 500, 1000], id: \.self) { Text("\($0) items") }
                }
                Picker("Delete after", selection: $controller.limits.maxDays) {
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("Never").tag(0)
                }
            } footer: {
                SettingsFooter("Pinned items are always kept. Items over 20 MB aren’t saved, and the oldest are removed if history passes 500 MB.")
            }
            Section {
                ForEach(controller.excludedApps, id: \.self) { id in
                    LabeledContent(appName(id)) {
                        Button("Remove", systemImage: "minus.circle") { controller.excludedApps.removeAll { $0 == id } }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add App…") { controller.chooseExcludedApp() }
            } header: {
                Text("Don’t record from these apps")
            }
        }
        .formStyle(.grouped)
    }

    private func appName(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            .map { FileManager.default.displayName(atPath: $0.path) } ?? id
    }
}
