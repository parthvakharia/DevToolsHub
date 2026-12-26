import AppKit
import Core
import Spaces
import SwiftUI

struct SpacesView: View {
    @Bindable var spaces: SpaceNames
    let permissions: PermissionCenter
    let preview: () -> Void
    /// Called when the permission for names in Mission Control was allowed or removed.
    let onPermissionChange: () -> Void

    var body: some View {
        Form {
            if !spaces.isAvailable {
                Section {
                    Label("This version of macOS didn’t give DevTools Hub the list of Spaces, so naming them isn’t available.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            ForEach(Array(spaces.displays.enumerated()), id: \.element.id) { index, display in
                Section {
                    ForEach(display.spaces) { space in
                        SpaceRow(spaces: spaces, space: space, isCurrent: space.uuid == display.currentUUID)
                    }
                } header: {
                    Text(Self.title(of: display, index: index, count: spaces.displays.count))
                } footer: {
                    if index == spaces.displays.count - 1 {
                        Text("Names stay with each Space when you reorder them in Mission Control, drag them to another display, or restart.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("When you switch Spaces") {
                Toggle("Show the Space’s name", isOn: $spaces.showsOverlay)
                Group {
                    LabeledContent("Position") { PositionPicker(position: $spaces.position) }
                    Picker("Size", selection: $spaces.size) {
                        ForEach(OverlaySize.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    LabeledContent("Stays for") {
                        HStack {
                            Slider(value: $spaces.duration, in: SpaceNames.durationRange, step: 0.5)
                            Text("\(spaces.duration, format: .number.precision(.fractionLength(1))) s")
                                .monospacedDigit()
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                    LabeledContent("") { Button("Preview", action: preview) }
                }
                .disabled(!spaces.showsOverlay)
            }
            Section("Menu bar") {
                Toggle("Show the current Space’s name in the menu bar", isOn: $spaces.showsInMenuBar)
            }
            Section {
                Toggle("Show names in Mission Control", isOn: $spaces.showsInMissionControl)
                if spaces.showsInMissionControl, !permissions.granted.contains(.accessibility) {
                    PermissionNotice(permission: .accessibility,
                                     message: "Names in Mission Control need Accessibility access", permissions: permissions)
                }
            } header: {
                Text("Mission Control")
            } footer: {
                Text("Covers “Desktop 1” with the name you gave it. Desktops without a name or color keep macOS’s label.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section { LoginToggle(title: "Open DevTools Hub at login") }
        }
        .formStyle(.grouped)
        .navigationTitle("Spaces")
        .refreshesPermissions(permissions)
        .onChange(of: permissions.granted) { onPermissionChange() }
        // Picks up Spaces added or moved in Mission Control, which macOS doesn't announce.
        .onAppear { spaces.refresh(announces: false) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            spaces.refresh(announces: false)
        }
    }

    static func title(of display: DisplaySpaces, index: Int, count: Int) -> String {
        if count == 1 { return "Spaces" }
        let screen = display.displayID == "Main" ? nil
            : NSScreen.screens.first { SpaceOverlayController.uuid(of: $0) == display.displayID }
        return screen?.localizedName ?? "Display \(index + 1)"
    }
}

private struct SpaceRow: View {
    let spaces: SpaceNames
    let space: SpaceInfo
    let isCurrent: Bool
    @State private var text = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        LabeledContent {
            HStack {
                TextField("Name", text: $text, prompt: Text(placeholder))
                    .labelsHidden()
                    .focused($isEditing)
                    // Saved when you press Return or leave the field, so the menu bar doesn't show half a name.
                    .onSubmit(save)
                    .onChange(of: isEditing) { if !isEditing { save() } }
                    .onDisappear(perform: save)
                Picker("Color", selection: Binding { spaces.color(for: space) } set: { spaces.setColor($0, for: space) }) {
                    Label { Text("Default") } icon: { Image(nsImage: SpaceColor.defaultSwatch) }
                        .tag(SpaceColor?.none)
                    ForEach(SpaceColor.allCases) { color in
                        Label { Text(color.title) } icon: { Image(nsImage: color.swatch) }
                            .tag(SpaceColor?.some(color))
                    }
                }
                .labelStyle(.titleAndIcon)
                .labelsHidden()
                .fixedSize()
                .help("The color of its name when you switch to it and in Mission Control")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: space.isFullScreen ? "arrow.up.left.and.arrow.down.right" : "rectangle")
                    .foregroundStyle(.secondary)
                Text(space.number.map { "Desktop \($0)" } ?? "Full screen")
                if isCurrent {
                    Text("Current").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.2), in: .capsule)
                }
            }
        }
        .onAppear { text = spaces.customName(for: space) }
        // Renamed elsewhere, such as from the command palette.
        .onChange(of: spaces.customName(for: space)) { _, stored in
            if !isEditing { text = stored }
        }
    }

    private func save() {
        guard text.trimmingCharacters(in: .whitespacesAndNewlines) != spaces.customName(for: space) else { return }
        spaces.rename(space, to: text)
        text = spaces.customName(for: space) // As stored: trimmed and at most 60 characters.
    }

    private var placeholder: String {
        space.isFullScreen ? spaces.name(for: space) : "Desktop \(space.number ?? 0)"
    }
}

/// A small screen with a spot for each position.
private struct PositionPicker: View {
    @Binding var position: OverlayPosition

    private let rows: [[OverlayPosition?]] = [
        [.topLeft, .topCenter, .topRight],
        [nil, .center, nil],
        [.bottomLeft, .bottomCenter, .bottomRight],
    ]

    var body: some View {
        VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { column in
                        if let spot = rows[row][column] {
                            Button {
                                position = spot
                            } label: {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(spot == position ? Color.accentColor : Color.secondary.opacity(0.25))
                                    .frame(width: 34, height: 16)
                            }
                            .buttonStyle(.plain)
                            .help(spot.title)
                            .accessibilityLabel(spot.title)
                            .accessibilityAddTraits(spot == position ? .isSelected : [])
                        } else {
                            Color.clear.frame(width: 34, height: 16)
                        }
                    }
                }
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
        .overlay(alignment: .bottom) {
            Text(position.title).font(.caption).foregroundStyle(.secondary).offset(y: 18)
        }
        .padding(.bottom, 18)
    }
}
