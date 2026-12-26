import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers
import Windows

/// The switcher's screen in the main window.
struct SwitcherView: View {
    @Bindable var controller: SwitcherController
    let hotkeys: HotkeyCenter
    let permissions: PermissionCenter

    private var shortcut: String { hotkeys.combos[SwitcherScope.all.hotkey.id]?.displayString ?? "your shortcut" }

    var body: some View {
        Group {
            if controller.isEnabled { settings } else { intro }
        }
        .navigationTitle("Window Switcher")
        .refreshesPermissions(permissions)
    }

    private var intro: some View {
        ContentUnavailableView {
            Label("Window Switcher", systemImage: "macwindow.on.rectangle")
        } description: {
            Text("Switch between windows instead of apps. Press \(shortcut) to open it.")
            Text("⌘Tab keeps working as usual, unless you choose it as the shortcut.")
        } actions: {
            Button("Turn On") { controller.isEnabled = true }.buttonStyle(.borderedProminent)
        }
    }

    private var settings: some View {
        Form {
            Section {
                Toggle("Window switcher", isOn: $controller.isEnabled)
                LoginToggle(title: "Open DevTools Hub at login")
                if !permissions.granted.contains(.accessibility) {
                    PermissionNotice(
                        permission: .accessibility, message: "Needs Accessibility to find and switch windows.",
                        permissions: permissions)
                }
            }
            Section {
                ForEach(SwitcherScope.hotkeys) { ShortcutRow(action: $0, hotkeys: hotkeys) }
                Picker("When you let go of the keys", selection: $controller.release) {
                    Text("Switch to the window").tag(SwitcherRelease.switchWindow)
                    Text("Keep the switcher open").tag(SwitcherRelease.stayOpen)
                    Text("Keep it open and search").tag(SwitcherRelease.search)
                }
            } header: {
                Text("Shortcuts")
            } footer: {
                SettingsFooter("You can use ⌘Tab and ⌘` here in place of the macOS ones. "
                    + "If another app such as AltTab already uses it, quit that app first.")
            }
            Section("Appearance") {
                Picker("Style", selection: $controller.style) {
                    Text("Previews").tag(SwitcherStyle.previews)
                    Text("App icons").tag(SwitcherStyle.icons)
                    Text("Titles").tag(SwitcherStyle.titles)
                }
                if controller.style == .previews, !permissions.granted.contains(.screenRecording) {
                    PermissionNotice(
                        permission: .screenRecording, message: "Needs Screen Recording. Until then, you’ll see app icons.",
                        permissions: permissions)
                }
                Picker("Size", selection: $controller.size) {
                    Text("Automatic").tag(SwitcherSize.automatic)
                    Text("Small").tag(SwitcherSize.small)
                    Text("Medium").tag(SwitcherSize.medium)
                    Text("Large").tag(SwitcherSize.large)
                }
                Toggle("Select windows by pointing at them", isOn: $controller.selectsOnHover)
            }
            Section("Show") {
                Picker("Order", selection: $controller.order) {
                    Text("Recently used").tag(SwitcherOrder.recent)
                    Text("App name").tag(SwitcherOrder.app)
                    Text("Window title").tag(SwitcherOrder.title)
                }
                Toggle("Windows on other desktops", isOn: $controller.includesOtherDesktops)
                Picker("Windows from", selection: $controller.includesOtherDisplays) {
                    Text("All screens").tag(true)
                    Text("The screen showing the switcher").tag(false)
                }
                Toggle("Minimized and hidden windows", isOn: $controller.includesMinimized)
                Toggle("Apps without open windows", isOn: $controller.includesAppsWithoutWindows)
                Toggle("Only the last used window of each app", isOn: $controller.onePerApp)
            }
            SwitcherExceptions(exceptions: $controller.exceptions)
            Section {
                LabeledContent("Next or previous window", value: "Press the shortcut again, or add ⇧")
                LabeledContent("Move around", value: "Arrow keys")
                LabeledContent("Search", value: "S")
                LabeledContent("Close the window", value: "W")
                LabeledContent("Minimize or restore it", value: "M")
                LabeledContent("Full screen on or off", value: "F")
                LabeledContent("Hide or show its app", value: "H")
                LabeledContent("Quit its app", value: "Q")
                LabeledContent("Cancel", value: "Esc")
            } header: {
                Text("Keys while it’s open")
            } footer: {
                SettingsFooter("Keep holding the shortcut’s keys while you press these. "
                    + "Once you’ve let go and are searching, use ⌘ with W, M, F, H and Q.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Apps to leave out, or to leave the shortcuts to.
private struct SwitcherExceptions: View {
    @Binding var exceptions: [SwitcherException]

    var body: some View {
        Section {
            ForEach($exceptions) { $exception in
                LabeledContent {
                    Toggle("Hide its windows", isOn: $exception.isHidden).toggleStyle(.checkbox)
                    Picker("Shortcuts", selection: $exception.pause) {
                        Text("Shortcuts work").tag(SwitcherException.Pause.never)
                        Text("Off in full screen").tag(SwitcherException.Pause.fullScreen)
                        Text("Off in this app").tag(SwitcherException.Pause.always)
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button("Remove \(exception.name)", systemImage: "minus.circle") {
                        let id = exception.id
                        exceptions.removeAll { $0.id == id }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                } label: {
                    Text(exception.name)
                }
            }
            Menu("Add App") {
                ForEach(openApps, id: \.processIdentifier) { app in
                    Button(app.localizedName ?? "App") { add(app.bundleIdentifier, app.localizedName) }
                }
                Divider()
                Button("Other…", action: chooseApp)
            }
            .fixedSize()
        } header: {
            Text("Exceptions")
        } footer: {
            SettingsFooter("Turning the shortcuts off in an app lets remote desktops and virtual machines use them instead.")
        }
    }

    private var openApps: [NSRunningApplication] {
        let added = Set(exceptions.map(\.bundleID))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier.map { !added.contains($0) } ?? false }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }

    private func add(_ bundleID: String?, _ name: String?) {
        guard let bundleID, !exceptions.contains(where: { $0.bundleID == bundleID }) else { return }
        exceptions.append(SwitcherException(bundleID: bundleID, name: name ?? bundleID))
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(filePath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        add(Bundle(url: url)?.bundleIdentifier, FileManager.default.displayName(atPath: url.path))
    }
}
