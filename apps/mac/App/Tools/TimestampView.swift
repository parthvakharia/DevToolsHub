import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class TimestampModel {
    var input = "" { didSet { if input != oldValue { update() } } }
    /// Empty means this Mac's time zone.
    var timeZoneID = UserDefaults.standard.string(forKey: "timestamp.timeZone") ?? "" {
        didSet {
            guard timeZoneID != oldValue else { return }
            UserDefaults.standard.set(timeZoneID, forKey: "timestamp.timeZone")
            update()
        }
    }
    private(set) var parsed: TimestampConverter.Parsed?
    private(set) var message: String?

    var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? .current }

    init() {
        input = String(Int(Date().timeIntervalSince1970))
        update()
    }

    func update() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        parsed = TimestampConverter.parse(text, timeZone: timeZone)
        message = text.isEmpty || parsed != nil ? nil
            : "Enter Unix time in seconds or milliseconds, or a date like 2025-01-31T09:30:00Z."
    }

    func setNow() { input = String(Int(Date().timeIntervalSince1970)) }

    /// Moves the time shown by some seconds, such as "in 3 hours".
    func shift(by seconds: TimeInterval) {
        guard let date = parsed?.date else { return }
        let new = date.addingTimeInterval(seconds)
        input = parsed?.unit == .milliseconds
            ? String(format: "%.0f", (new.timeIntervalSince1970 * 1000).rounded(.down))
            : String(format: "%.0f", new.timeIntervalSince1970.rounded(.down))
    }

    static let commonZones = ["UTC", "America/Los_Angeles", "America/New_York", "Europe/London", "Europe/Berlin",
                              "Asia/Kolkata", "Asia/Singapore", "Asia/Tokyo", "Australia/Sydney"]
}

struct TimestampView: View {
    @Bindable var model: TimestampModel

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Time", text: $model.input, prompt: Text("1700000000, 1700000000000 or 2025-01-31T09:30:00Z"))
                        .font(.body.monospaced())
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                    Button("Now") { model.setNow() }
                    PasteButton { model.input = $0 }
                }
                if let message = model.message { ErrorLabel(message) }
                if let unit = model.parsed?.unit {
                    Text("Read as Unix time in \(unit.rawValue).").font(.callout).foregroundStyle(.secondary)
                }
                Picker("Show in", selection: $model.timeZoneID) {
                    Text("This Mac (\(TimeZone.current.identifier))").tag("")
                    Divider()
                    ForEach(TimestampModel.commonZones, id: \.self) { Text($0).tag($0) }
                    Divider()
                    ForEach(TimeZone.knownTimeZoneIdentifiers.filter { !TimestampModel.commonZones.contains($0) }, id: \.self) {
                        Text($0).tag($0)
                    }
                }
                HStack {
                    Text("Move")
                    ForEach([(-86_400.0, "−1 day"), (-3_600, "−1 hour"), (3_600, "+1 hour"), (10_800, "+3 hours"), (86_400, "+1 day")],
                            id: \.0) { seconds, title in
                        Button(title) { model.shift(by: seconds) }
                    }
                }
                .disabled(model.parsed == nil)
            }
            if let date = model.parsed?.date {
                Section("Formats") {
                    // Updates the relative time while you watch.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        ForEach(TimestampConverter.rows(for: date, timeZone: model.timeZone, now: context.date)) { row in
                            LabeledContent(row.label) {
                                HStack {
                                    Text(row.value).font(.body.monospaced()).textSelection(.enabled)
                                    CopyButton(text: row.value).labelStyle(.iconOnly).buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Timestamp")
    }
}
