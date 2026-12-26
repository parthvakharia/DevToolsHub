import Core
import ServiceManagement
import SwiftUI
import Windows

struct GeneralSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                LoginToggle()
                Toggle("Always show in the Dock and ⌘Tab", isOn: $model.staysInDock)
            } footer: {
                SettingsFooter("DevTools Hub stays in the menu bar when you close this window. "
                    + "Unless you turn this on, it leaves the Dock and ⌘Tab until you open the window again.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }
}

/// Opens the whole app at login. Also on the screens of features that only work while the app is running,
/// where it's the same setting as in General.
struct LoginToggle: View {
    var title = "Open at login"
    @State private var loginItem = LoginItem()

    var body: some View {
        Toggle(title, isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
            .onAppear { loginItem.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                loginItem.refresh()
            }
        if loginItem.status == .requiresApproval {
            LabeledContent("Approve DevTools Hub in System Settings to finish.") {
                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        if let message = loginItem.errorMessage {
            Text(message).foregroundStyle(.red)
        }
    }
}

struct ShortcutSettingsView: View {
    let hotkeys: HotkeyCenter

    var body: some View {
        Form {
            Section {
                ForEach(AppModel.generalHotkeys) { ShortcutRow(action: $0, hotkeys: hotkeys) }
            } footer: {
                SettingsFooter("These work in every app. Click a shortcut to change it, or press Esc to cancel. "
                    + "Conflicts with macOS are detected, but conflicts with other apps may not be.")
            }
            Section("Window Switcher") {
                ForEach(SwitcherScope.hotkeys) { ShortcutRow(action: $0, hotkeys: hotkeys) }
            }
            Section("Window Management") {
                ForEach(WindowAction.hotkeys) { ShortcutRow(action: $0, hotkeys: hotkeys) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Shortcuts")
    }
}

struct ShortcutRow: View {
    let action: HotkeyAction
    let hotkeys: HotkeyCenter
    @State private var problem: HotkeyProblem?

    var body: some View {
        LabeledContent {
            HStack {
                ShortcutRecorder(action: action, hotkeys: hotkeys, problem: $problem)
                Menu {
                    Button("Reset to Default") { problem = hotkeys.reset(action) }
                    Button("Remove Shortcut") { problem = hotkeys.set(nil, for: action) }
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("More options")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        } label: {
            Text(action.title)
            if hotkeys.disabled.contains(action.id) { Text("Works once you turn this feature on.") }
            if let message = (problem ?? hotkeys.problems[action.id])?.message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }
}

/// A button that listens for the next key press and saves it as the shortcut.
private struct ShortcutRecorder: View {
    let action: HotkeyAction
    let hotkeys: HotkeyCenter
    @Binding var problem: HotkeyProblem?
    @State private var monitor: Any?

    var body: some View {
        Button {
            monitor == nil ? start() : stop()
        } label: {
            Text(monitor == nil ? hotkeys.combos[action.id]?.displayString ?? "None" : "Type shortcut…")
                .frame(minWidth: 110)
        }
        .accessibilityLabel("Shortcut for \(action.title)")
        .accessibilityValue(hotkeys.combos[action.id]?.displayString ?? "None")
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        problem = nil
        hotkeys.pause()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let combo = KeyCombo(keyCode: event.keyCode, flags: event.modifierFlags)
            let isPlainEscape = event.keyCode == 53 && combo.modifiers == 0
            if isPlainEscape {
                stop()
            } else {
                problem = hotkeys.set(combo, for: action)
                if problem == nil { stop() }
            }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        hotkeys.resume()
    }
}

struct PermissionSettingsView: View {
    @Bindable var permissions: PermissionCenter

    var body: some View {
        Form {
            Section {
                ForEach(Permission.allCases) { permission in
                    LabeledContent {
                        if permissions.granted.contains(permission) {
                            Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else if permissions.requested.contains(permission) {
                            PermissionButtons(permission: permission, permissions: permissions)
                        } else {
                            Button("Allow…") { permissions.request(permission) }
                        }
                    } label: {
                        Label(permission.title, systemImage: permission.symbol)
                        Text(permission.reason)
                        if permissions.requested.contains(permission), !permissions.granted.contains(permission) {
                            Text("Answer the macOS prompt first. It may be behind another window.")
                            Text(permissions.staleHint(for: permission))
                        }
                    }
                }
            } header: {
                Text("You can skip these for now. Developer tools work without them.")
            } footer: {
                Text("Everything stays on this Mac. macOS may ask you to reopen the app after a change.")
            }
            Section {
                Toggle("Remind me at launch if a feature I’ve turned on needs a permission", isOn: $permissions.remindsAtLaunch)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Permissions")
        .refreshesPermissions(permissions)
    }
}

/// A note under a group of settings. Without a header, macOS would align it to the right.
struct SettingsFooter: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Says which permission a feature is missing, with a button to allow it.
struct PermissionNotice: View {
    let permission: Permission
    let message: String
    let permissions: PermissionCenter

    var body: some View {
        LabeledContent {
            if permissions.requested.contains(permission) {
                PermissionButtons(permission: permission, permissions: permissions)
            } else {
                Button("Allow…") { permissions.request(permission) }
            }
        } label: {
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            if permissions.requested.contains(permission) { Text(permissions.staleHint(for: permission)) }
        }
    }
}

/// For a permission already asked for: turn it on, or start over if it's on but doesn't count.
private struct PermissionButtons: View {
    let permission: Permission
    let permissions: PermissionCenter

    var body: some View {
        VStack(alignment: .trailing) {
            Button("Open Settings") { permissions.openSettings(for: permission) }
            Button("Reset and Reopen") { Task { await permissions.reset(permission) } }
                .help("Removes DevTools Hub’s old \(permission.title) entry, reopens the app and asks again")
        }
    }
}

private extension PermissionCenter {
    func staleHint(for permission: Permission) -> String {
        resetFailed.contains(permission)
            ? "That didn’t work. In System Settings, select DevTools Hub, click −, then add it again and reopen the app."
            : "Already on in System Settings? Click Reset and Reopen, then allow it again."
    }
}

extension View {
    /// Permissions can change while a screen is open, and macOS doesn't announce it.
    func refreshesPermissions(_ permissions: PermissionCenter) -> some View {
        task {
            while !Task.isCancelled {
                permissions.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
