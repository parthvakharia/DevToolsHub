import AppKit
import Awake
import Core
import SwiftUI

/// Keep Awake's screen: a dial to turn it on or off, how long, and options.
struct KeepAwakeView: View {
    @Bindable var awake: KeepAwake
    let hotkeys: HotkeyCenter
    @State private var untilTime = KeepAwakeView.nextQuarterHour(after: .now.addingTimeInterval(3600))
    private let hasBattery = BatteryState.current() != nil

    var body: some View {
        Form {
            Section { header }
            Section("Stay awake") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                    ForEach(AwakeLimit.presets, id: \.self) { limit in
                        LimitButton(title: limit.title, isCurrent: awake.session?.limit == limit) { awake.start(limit) }
                    }
                }
                .padding(.vertical, 2)
                LabeledContent("Until a time") {
                    HStack {
                        DatePicker("Time", selection: $untilTime, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                        Button("Start") { awake.start(.until(Self.nextOccurrence(of: untilTime))) }
                    }
                }
                LabeledContent("While an app is open") { AppMenu(awake: awake) }
            }
            Section {
                Toggle(isOn: Binding(get: { awake.kind == .display }, set: { awake.kind = $0 ? .display : .system })) {
                    Text("Keep the display on")
                    Text(awake.kind == .display
                        ? "The screen stays on and doesn’t lock."
                        : "The screen can turn off and lock, while downloads, builds and music carry on.")
                }
                if hasBattery {
                    Picker("Turn off when the battery falls to", selection: $awake.batteryFloor) {
                        Text("Never").tag(Int?.none)
                        ForEach([10, 20, 30, 50], id: \.self) { Text("\($0)%").tag(Int?.some($0)) }
                    }
                }
                Picker("The dial, menu bar and shortcut turn it on for", selection: $awake.shortcutLimit) {
                    ForEach(AwakeLimit.presets, id: \.self) { Text($0.title).tag($0) }
                }
                ShortcutRow(action: AppModel.keepAwake, hotkeys: hotkeys)
            } footer: {
                Text("Keep Awake uses the same macOS setting as the caffeinate command, so it needs no permissions. "
                    + "If DevTools Hub quits, your Mac sleeps as usual. Closing the lid still puts it to sleep.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Keep Awake")
    }

    private var header: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: 20) {
                Dial(awake: awake)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title.weight(.semibold)).monospacedDigit()
                    Text(subtitle).foregroundStyle(.secondary)
                    if let problem = awake.problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    if awake.isOn {
                        HStack {
                            if awake.session?.end != nil {
                                Button("+15 min") { awake.extend(minutes: 15) }
                                Button("+1 h") { awake.extend(minutes: 60) }
                            }
                            Button("Turn Off") { awake.stop() }
                        }
                        .padding(.top, 6)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
        }
    }

    private var title: String {
        guard let session = awake.session else { return "Off" }
        guard let remaining = awake.remaining, session.end != nil else { return "On" }
        let seconds = Int(remaining.rounded(.up))
        let (h, m, s) = (seconds / 3600, seconds % 3600 / 60, seconds % 60)
        return (h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)) + " left"
    }

    private var subtitle: String {
        guard let session = awake.session else {
            return awake.lastEnding.map { "\($0). Your Mac sleeps as usual." } ?? "Your Mac sleeps and locks as usual."
        }
        let what = awake.kind == .display ? "Mac and display stay awake" : "Mac stays awake, display can sleep"
        switch session.limit {
        case .indefinitely: return "\(what) until you turn it off"
        case .whileRunning(_, let name): return "\(what) while \(name) is open"
        case .minutes, .until:
            return "\(what) until \(session.end?.formatted(date: .omitted, time: .shortened) ?? "")"
        }
    }

    /// The next time this clock time comes round: today, or tomorrow if it's passed.
    static func nextOccurrence(of time: Date) -> Date {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.nextDate(after: .now, matching: parts, matchingPolicy: .nextTime) ?? time
    }

    static func nextQuarterHour(after date: Date) -> Date {
        let quarter: TimeInterval = 15 * 60
        return Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / quarter).rounded(.up) * quarter)
    }
}

/// A large round button. The ring shows how much of a timed session is left.
private struct Dial: View {
    let awake: KeepAwake

    var body: some View {
        let progress = awake.session?.duration.flatMap { total in awake.remaining.map { $0 / max(total, 1) } } ?? 1
        Button {
            awake.toggle()
        } label: {
            ZStack {
                Circle()
                    .fill(awake.isOn
                        ? AnyShapeStyle(LinearGradient(colors: [.teal, .cyan.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                        : AnyShapeStyle(.quaternary))
                Circle()
                    .trim(from: 0, to: awake.isOn ? progress : 0)
                    .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(5)
                    .animation(.linear(duration: 1), value: progress)
                Image(systemName: awake.isOn ? "cup.and.heat.waves.fill" : "cup.and.saucer")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(awake.isOn ? .white : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 104, height: 104)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(awake.isOn ? "Turn off Keep Awake" : "Turn on Keep Awake")
        .help(awake.isOn ? "Turn off" : "Turn on for \(awake.shortcutLimit.title.lowercased())")
        .animation(.easeInOut(duration: 0.2), value: awake.isOn)
    }
}

private struct LimitButton: View {
    let title: String
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        if isCurrent {
            Button(action: action) { Text(title).frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .accessibilityAddTraits(.isSelected)
        } else {
            Button(action: action) { Text(title).frame(maxWidth: .infinity) }
                .buttonStyle(.bordered)
        }
    }
}

/// Running apps to stay awake for, such as Xcode during a long build.
private struct AppMenu: View {
    let awake: KeepAwake

    var body: some View {
        Menu("Choose App") {
            ForEach(apps, id: \.bundleIdentifier) { app in
                Button {
                    if let id = app.bundleIdentifier { awake.start(.whileRunning(bundleID: id, name: app.localizedName ?? id)) }
                } label: {
                    Label {
                        Text(app.localizedName ?? app.bundleIdentifier ?? "App")
                    } icon: {
                        if let icon = app.icon { Image(nsImage: Self.small(icon)) }
                    }
                }
            }
        }
        .fixedSize()
    }

    private var apps: [NSRunningApplication] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .filter { seen.insert($0.bundleIdentifier ?? "").inserted }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }

    private static func small(_ image: NSImage) -> NSImage {
        let copy = image.copy() as? NSImage ?? image
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }
}
