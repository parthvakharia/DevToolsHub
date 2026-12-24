import AppKit
import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class PortsModel {
    private(set) var ports: [ListeningPort] = []
    private(set) var message: String?
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    var query = ""
    /// Asks before stopping. Set while the confirmation is showing.
    var pendingStop: ListeningPort?
    /// Shown when a process ignores a normal stop request.
    var pendingForce: ListeningPort?

    var shown: [ListeningPort] { ports.filter { PortList.matches($0, query: query) } }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        _ = await load()
    }

    /// Always runs lsof, even while a refresh is running, so stopping checks a fresh list.
    @discardableResult
    private func load() async -> Bool {
        do {
            let output = try await inBackground { try Self.runLsof() }
            ports = PortList.parse(output)
            message = nil
            hasLoaded = true
            return true
        } catch {
            message = error.localizedDescription
            hasLoaded = true
            return false
        }
    }

    /// Lists only this user's processes, since lsof can't see other users' without admin rights.
    private nonisolated static func runLsof() throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = PortList.lsofArguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        // Read before waiting, so a full pipe can't block lsof.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // lsof exits with 1 when nothing is listening.
        guard process.terminationStatus == 0 || process.terminationStatus == 1 else {
            throw ToolError("Couldn’t list ports (lsof exited with \(process.terminationStatus)).")
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Asks the process to quit (SIGTERM), so it can clean up. If it is still there a moment later,
    /// offers to force it.
    func stop(_ entry: ListeningPort, force: Bool = false) async {
        guard entry.pid != ProcessInfo.processInfo.processIdentifier, entry.pid > 1 else { return }
        // The list can be a few seconds old. Make sure the same process still has the port, so a
        // reused process ID can't stop something else.
        guard await load() else { return }
        guard ports.contains(where: { $0.pid == entry.pid && $0.port == entry.port && $0.command == entry.command }) else {
            message = "\(entry.command) is no longer on port \(entry.port)."
            return
        }
        if kill(entry.pid, force ? SIGKILL : SIGTERM) != 0 {
            let reason = errno == EPERM ? "It belongs to another user or to the system." : String(cString: strerror(errno))
            message = "Couldn’t stop \(entry.command) (\(entry.pid)). \(reason)"
            return
        }
        message = nil
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(200))
            if kill(entry.pid, 0) != 0 { break } // Gone.
        }
        await load()
        if !force, kill(entry.pid, 0) == 0, ports.contains(where: { $0.pid == entry.pid }) {
            pendingForce = entry
        }
    }

    func showInActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
}

struct PortsView: View {
    @Bindable var model: PortsModel
    /// False when the window is closed or another app is in front, so polling stops.
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Search", text: $model.query, prompt: Text("Port, process or PID"))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                Spacer()
                if model.isLoading { ProgressView().controlSize(.small) }
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                    .keyboardShortcut("r")
            }
            if let message = model.message { ErrorLabel(message) }
            if model.hasLoaded && model.shown.isEmpty {
                ContentUnavailableView(
                    model.query.isEmpty ? "Nothing is listening" : "No matches",
                    systemImage: "network",
                    description: Text(model.query.isEmpty ? "Servers you start, such as on port 3000, show here." : ""))
            } else {
                Table(model.shown) {
                    TableColumn("Port") { Text(String($0.port)).monospacedDigit().bold() }.width(min: 50, ideal: 60, max: 80)
                    TableColumn("Process") { entry in
                        HStack {
                            if let icon = Self.icon(for: entry.pid) {
                                Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                            }
                            Text(entry.command)
                        }
                    }
                    TableColumn("PID") { Text(String($0.pid)).monospacedDigit() }.width(min: 50, ideal: 60, max: 80)
                    TableColumn("Address") { entry in
                        Text(entry.isLocalOnly ? "This Mac only" : entry.addresses.contains("*") ? "All networks" : entry.addresses.joined(separator: ", "))
                            .foregroundStyle(entry.isLocalOnly ? .secondary : .primary)
                            .help(entry.addresses.joined(separator: ", "))
                    }
                    TableColumn("") { entry in
                        HStack {
                            if let url = URL(string: "http://localhost:\(entry.port)") {
                                Button("Open", systemImage: "safari") { NSWorkspace.shared.open(url) }
                                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Open http://localhost:\(entry.port) in your browser")
                            }
                            Button("Stop") { model.pendingStop = entry }
                        }
                    }
                    .width(min: 90, ideal: 100)
                }
            }
            Text("Shows your own processes. Stopping asks the process to quit, so it can save its work.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .navigationTitle("Ports")
        // Keeps the list current while you're looking at it, and stops when the window closes or you
        // switch to another app. Coming back refreshes at once.
        .task(id: appearsActive) {
            guard appearsActive else { return }
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .confirmationDialog(
            "Stop \(model.pendingStop?.command ?? "") on port \(model.pendingStop.map { String($0.port) } ?? "")?",
            isPresented: Binding(get: { model.pendingStop != nil }, set: { if !$0 { model.pendingStop = nil } }),
            presenting: model.pendingStop
        ) { entry in
            Button("Stop", role: .destructive) { Task { await model.stop(entry) } }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text("Process \(entry.pid) will be asked to quit. Anything it hasn’t saved may be lost.")
        }
        .confirmationDialog(
            "\(model.pendingForce?.command ?? "The process") didn’t quit",
            isPresented: Binding(get: { model.pendingForce != nil }, set: { if !$0 { model.pendingForce = nil } }),
            presenting: model.pendingForce
        ) { entry in
            Button("Force Quit", role: .destructive) { Task { await model.stop(entry, force: true) } }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text("Force quitting stops process \(entry.pid) at once, without letting it clean up.")
        }
    }

    private static func icon(for pid: Int32) -> NSImage? {
        NSRunningApplication(processIdentifier: pid)?.icon
    }
}
