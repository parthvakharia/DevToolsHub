import AppKit
import DevTools
import Observation
import SwiftUI

/// What a text view should highlight.
struct FindHighlight: Equatable {
    var query = ""
    var current: Range<Int>?
    /// Goes up each time the view should scroll to the current match.
    var jump = 0
}

/// Search in one text, done in the background.
@MainActor
@Observable
final class PaneFind {
    private(set) var count = 0
    private(set) var number: Int?
    private(set) var highlight = FindHighlight()
    private(set) var isSearching = false
    @ObservationIgnored private var text = ""
    @ObservationIgnored private var query = ""
    @ObservationIgnored private var search: TextSearch?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The match to return to when the text changes, such as from formatted text to a tree. Counting
    /// matches keeps the input and the result on the same one, though they're laid out differently.
    @ObservationIgnored private var lastNumber = 0

    func startOver() { lastNumber = 0 }

    /// Keeps the place, and doesn't scroll away from what's being typed.
    func setText(_ new: String) {
        text = new
        run(delay: 0, jumps: false)
    }

    func setQuery(_ new: String) {
        query = new
        run(delay: 150, jumps: true)
    }

    private func run(delay: Int, jumps: Bool) {
        work?.cancel()
        search = nil
        guard !query.isEmpty, !text.isEmpty else {
            isSearching = false
            count = 0
            number = nil
            highlight = FindHighlight(query: query, jump: highlight.jump)
            return
        }
        isSearching = true
        let start = highlight.current?.lowerBound ?? 0
        work = Task { [text, query, lastNumber] in
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard !Task.isCancelled, let (search, match) = try? await inBackground({
                let search = try TextSearch(query, in: TextBytes(text))
                return (search, jumps ? search.match(from: start) : search.match(min(lastNumber, search.count - 1)))
            }), !Task.isCancelled else { return }
            self.search = search
            isSearching = false
            count = search.count
            show(match, jumps: jumps)
        }
    }

    private func show(_ match: TextSearch.Match?, jumps: Bool = true) {
        number = match?.number
        if let number { lastNumber = number }
        highlight = FindHighlight(query: query, current: match?.range, jump: highlight.jump + (jumps && match != nil ? 1 : 0))
    }

    /// Goes around at either end.
    func step(_ distance: Int) {
        guard let search, count > 0 else { return }
        show(search.match(((number ?? -1) + distance + count) % count))
    }
}

/// One search for a tool's input and result.
@MainActor
@Observable
final class FindState {
    let input = PaneFind()
    let result = PaneFind()
    private(set) var isShown = false
    /// Goes up each time the search box should take the keyboard.
    private(set) var focusRequest = 0

    var query = "" {
        didSet {
            guard query != oldValue else { return }
            if isShown { send(query) }
        }
    }

    func show() {
        focusRequest += 1
        guard !isShown else { return }
        isShown = true
        send(query)
    }

    func hide() {
        isShown = false
        send("")
    }

    /// Call when the text is cleared.
    func startOver() {
        input.startOver()
        result.startOver()
    }

    func step(_ distance: Int) {
        input.step(distance)
        result.step(distance)
    }

    private func send(_ query: String) {
        input.setQuery(query)
        result.setQuery(query)
    }
}

struct FindBar: View {
    @Bindable var find: FindState
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 14) {
            TextField("Find in input and result", text: $find.query)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 140, maxWidth: 280)
                .focused($isFocused)
                .onSubmit {
                    find.step(NSEvent.modifierFlags.contains(.shift) ? -1 : 1)
                    isFocused = true
                }
                .onExitCommand { find.hide() }
            PaneFindStatus(title: "Input", pane: find.input)
            PaneFindStatus(title: "Result", pane: find.result)
            Spacer(minLength: 0)
            // ⌘G and ⇧⌘G move in both at once, like Return.
            Group {
                Button("Find Next") { find.step(1) }.keyboardShortcut("g")
                Button("Find Previous") { find.step(-1) }.keyboardShortcut("g", modifiers: [.command, .shift])
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            Button("Done") { find.hide() }
        }
        .onAppear { isFocused = true }
        .onChange(of: find.focusRequest) { isFocused = true }
    }
}

private struct PaneFindStatus: View {
    let title: String
    let pane: PaneFind

    var body: some View {
        HStack(spacing: 4) {
            Text("\(title): \(status)").monospacedDigit().lineLimit(1)
            Button("Previous in \(title)", systemImage: "chevron.up") { pane.step(-1) }
            Button("Next in \(title)", systemImage: "chevron.down") { pane.step(1) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .disabled(pane.count == 0)
        .font(.callout)
    }

    private var status: String {
        if pane.isSearching { return "…" }
        if pane.highlight.query.isEmpty { return "–" }
        guard pane.count > 0, let number = pane.number else { return "none" }
        return "\((number + 1).formatted()) of \(pane.count.formatted())"
    }
}

enum FindColor {
    static let match = NSColor.systemYellow.withAlphaComponent(0.35)
    static let current = NSColor.systemOrange.withAlphaComponent(0.75)
}
