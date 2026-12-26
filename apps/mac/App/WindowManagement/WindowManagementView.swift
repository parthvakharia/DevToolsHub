import Core
import SwiftUI
import Windows

/// Window management's screen in the main window.
struct WindowManagementView: View {
    @Bindable var controller: WindowManagementController
    let hotkeys: HotkeyCenter
    let permissions: PermissionCenter

    var body: some View {
        Group {
            if controller.isEnabled { settings } else { intro }
        }
        .navigationTitle("Window Management")
        .refreshesPermissions(permissions)
    }

    private var intro: some View {
        ContentUnavailableView {
            Label("Window Management", systemImage: "rectangle.split.2x1")
        } description: {
            Text("Move and resize the window you’re using with the keyboard, such as "
                + "\(shortcut(.leftHalf)) for the left half of the screen.")
            Text("Most shortcuts are the same as Rectangle’s, and you can change them.")
        } actions: {
            Button("Turn On") { controller.isEnabled = true }.buttonStyle(.borderedProminent)
        }
    }

    private var settings: some View {
        Form {
            Section {
                Toggle("Arrange windows with shortcuts", isOn: $controller.isEnabled)
                LoginToggle(title: "Open DevTools Hub at login")
                if !permissions.granted.contains(.accessibility) {
                    PermissionNotice(
                        permission: .accessibility, message: "Needs Accessibility to move windows.",
                        permissions: permissions)
                }
                if let rival = controller.runningRival {
                    Label("\(rival) is also running. Quit it, or both apps may move your windows.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if let problem = controller.lastProblem {
                    LabeledContent("Last shortcut didn’t work", value: problem)
                }
                Toggle(isOn: $controller.cyclesSizes) {
                    Text("Press again to change size")
                    Text("Halves and quarters go from one half to two thirds, then one third.")
                }
                Picker("Gap around windows", selection: $controller.gap) {
                    Text("None").tag(0)
                    ForEach([4, 8, 12, 16, 24], id: \.self) { Text("\($0) points").tag($0) }
                }
            }
            ForEach(WindowAction.Group.allCases, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(WindowAction.allCases.filter { $0.group == group }) { action in
                        HStack(spacing: 12) {
                            WindowActionIcon(action: action)
                            ShortcutRow(action: action.hotkey, hotkeys: hotkeys)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func shortcut(_ action: WindowAction) -> String {
        hotkeys.combos[action.hotkey.id]?.displayString ?? "a shortcut"
    }
}

/// A small drawing of where the window goes.
private struct WindowActionIcon: View {
    let action: WindowAction

    var body: some View {
        Group {
            if let portion = action.portion() {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(.secondary)
                    .overlay {
                        GeometryReader { proxy in
                            let size = proxy.size
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(.tint)
                                .frame(width: portion.width * size.width, height: portion.height * size.height)
                                .offset(x: portion.minX * size.width, y: portion.minY * size.height)
                        }
                        .padding(2.5)
                    }
            } else {
                Image(systemName: symbol).foregroundStyle(.tint)
            }
        }
        .frame(width: 26, height: 18)
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch action {
        case .maximizeHeight: "arrow.up.and.down"
        case .center: "dot.squareshape"
        case .wider: "arrow.left.and.line.vertical.and.arrow.right"
        case .narrower: "arrow.right.and.line.vertical.and.arrow.left"
        case .larger: "plus.magnifyingglass"
        case .smaller: "minus.magnifyingglass"
        case .restore: "arrow.uturn.backward"
        case .nextDisplay: "arrow.right.square"
        case .previousDisplay: "arrow.left.square"
        default: "macwindow"
        }
    }
}
