import AppKit
import SwiftUI
import Windows

/// The pop-up's contents.
struct SwitcherPanelView: View {
    static let searchHeight: CGFloat = 48

    @Bindable var state: SwitcherState
    let style: SwitcherStyle
    let previews: WindowPreviews?
    let hover: ((Int) -> Void)?
    let choose: (Int) -> Void
    @FocusState private var isSearchFocused: Bool

    @MainActor
    static func size(_ state: SwitcherState) -> CGSize {
        CGSize(width: state.layout.size.width, height: state.layout.size.height + (state.isSearching ? searchHeight : 0))
    }

    var body: some View {
        let size = Self.size(state)
        VStack(spacing: 0) {
            if state.isSearching { searchBar }
            if state.windows.isEmpty {
                Text("No matching windows").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
        }
        .frame(width: size.width, height: size.height)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.separator) }
    }

    private var searchBar: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search windows", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isSearchFocused)
            }
            .padding(.horizontal, SwitcherLayout.padding)
            .frame(maxHeight: .infinity)
            Divider()
        }
        .frame(height: Self.searchHeight)
        .onAppear { isSearchFocused = true }
    }

    private var list: some View {
        let layout = state.layout
        let columns = Array(
            repeating: GridItem(.fixed(layout.tile.width), spacing: SwitcherLayout.spacing), count: layout.columns)
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: SwitcherLayout.spacing(style)) {
                    ForEach(Array(state.windows.enumerated()), id: \.element.id) { index, window in
                        let isSelected = index == state.selection.index
                        Group {
                            if style == .titles {
                                SwitcherRow(window: window, isSelected: isSelected)
                            } else {
                                SwitcherTile(window: window, preview: previews?.images[window.id], isSelected: isSelected)
                            }
                        }
                        .frame(width: layout.tile.width, height: layout.tile.height)
                        .contentShape(.rect)
                        .overlay { if let hover { PointerArea { hover(index) } } }
                        .onTapGesture { choose(index) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(window.title), \(window.appName)")
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(SwitcherLayout.padding)
            }
            .scrollIndicators(.never)
            .onChange(of: state.selected?.id, initial: true) { _, id in
                if let id { scroll.scrollTo(id) }
            }
        }
    }
}

/// Notices the pointer even though the pop-up isn't the active window. Clicks go through it.
private struct PointerArea: NSViewRepresentable {
    let action: () -> Void

    final class AreaView: NSView {
        var action: () -> Void = {}

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { action() }
        override func mouseMoved(with event: NSEvent) { action() }
    }

    func makeNSView(context: Context) -> AreaView { AreaView() }
    func updateNSView(_ view: AreaView, context: Context) { view.action = action }
}

private extension WindowEntry {
    @MainActor var icon: NSImage {
        NSRunningApplication(processIdentifier: pid)?.icon ?? NSWorkspace.shared.icon(for: .applicationBundle)
    }

    var placeSymbol: String? {
        switch place {
        case .onScreen: nil
        case .otherDesktop: "rectangle.on.rectangle"
        case .minimized: "arrow.down.right.and.arrow.up.left"
        case .hidden: "eye.slash"
        case .noWindow: "app.dashed"
        }
    }
}

private extension View {
    func switcherHighlight(_ isSelected: Bool) -> some View {
        background(isSelected ? Color.accentColor.opacity(0.3) : .clear, in: .rect(cornerRadius: 10))
            .overlay {
                if isSelected { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2) }
            }
    }
}

private struct SwitcherTile: View {
    let window: WindowEntry
    let preview: CGImage?
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let preview {
                    Image(decorative: preview, scale: 1)
                        .resizable().interpolation(.high).scaledToFit()
                        .clipShape(.rect(cornerRadius: 5))
                } else {
                    Image(nsImage: window.icon).resizable().scaledToFit().frame(maxWidth: 96, maxHeight: 96)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 5) {
                if preview != nil { Image(nsImage: window.icon).resizable().frame(width: 18, height: 18) }
                Text(window.title).font(.callout).lineLimit(1).truncationMode(.tail)
                if let symbol = window.placeSymbol {
                    Image(systemName: symbol).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(height: 20)
        }
        .padding(8)
        .switcherHighlight(isSelected)
    }
}

/// One line of the titles style.
private struct SwitcherRow: View {
    let window: WindowEntry
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: window.icon).resizable().scaledToFit().padding(.vertical, 4)
            Text(window.title).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            if window.title != window.appName {
                Text(window.appName).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1)
            }
            if let symbol = window.placeSymbol {
                Image(systemName: symbol).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .switcherHighlight(isSelected)
    }
}
