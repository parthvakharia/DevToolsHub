import AppKit
import Carbon.HIToolbox
import Core
import Observation
import Windows

/// Window management's settings and shortcuts.
@MainActor
@Observable
final class WindowManagementController {
    private enum Key {
        static let enabled = "windows.enabled"
        static let cyclesSizes = "windows.cyclesSizes"
        static let gap = "windows.gap"
    }

    @ObservationIgnored private let mover = WindowMover()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored var onEnabledChange: (Bool) -> Void = { _ in }
    @ObservationIgnored var onMissingPermission: () -> Void = {}

    /// Why the last shortcut didn't work, shown on the window management screen.
    private(set) var lastProblem: String?

    /// Off until the user turns it on, because it takes over about 20 shortcuts.
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: Key.enabled)
            onEnabledChange(isEnabled)
        }
    }
    var cyclesSizes: Bool { didSet { defaults.set(cyclesSizes, forKey: Key.cyclesSizes) } }
    var gap: Int { didSet { defaults.set(gap, forKey: Key.gap) } }

    init() {
        defaults.register(defaults: [Key.cyclesSizes: true])
        isEnabled = defaults.bool(forKey: Key.enabled)
        cyclesSizes = defaults.bool(forKey: Key.cyclesSizes)
        gap = defaults.integer(forKey: Key.gap)
    }

    func perform(_ action: WindowAction) {
        guard PermissionCenter.systemStatus(.accessibility) else { return onMissingPermission() }
        guard let app = NSWorkspace.shared.frontmostApplication else { return NSSound.beep() }
        let areas = WindowMover.displayAreas()
        let options = WindowMover.Options(cyclesSizes: cyclesSizes, gap: CGFloat(gap))
        let name = app.localizedName ?? "the app"
        Task {
            let outcome = await mover.perform(action, app: app.processIdentifier, areas: areas, options: options)
            lastProblem = describe(outcome).map { "\(action.title), \(name): \($0)" }
            if lastProblem != nil { NSSound.beep() }
        }
    }

    private func describe(_ outcome: WindowMover.Outcome) -> String? {
        switch outcome {
        case .moved: nil
        case .noWindow: "no window found"
        case .fullScreen: "full-screen windows can’t be arranged"
        case .noDisplay: "no display found"
        case .nothingToRestore: "nothing to restore"
        case .onlyOneDisplay: "only one display is connected"
        case .refused(let code): "the window can’t be moved (error \(code))"
        }
    }

    /// Other window managers that would react to the same shortcuts.
    var runningRival: String? {
        let rivals = ["com.knollsoft.Rectangle", "com.knollsoft.Hookshot", "com.crowdcafe.windowmagnet"]
        return NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier.map(rivals.contains) ?? false }?.localizedName
    }
}

extension WindowAction {
    static let hotkeys = allCases.map(\.hotkey)

    init?(hotkeyID: String) {
        guard hotkeyID.hasPrefix(Self.hotkeyPrefix) else { return nil }
        self.init(rawValue: String(hotkeyID.dropFirst(Self.hotkeyPrefix.count)))
    }

    var hotkey: HotkeyAction {
        HotkeyAction(id: Self.hotkeyPrefix + rawValue, title: title, defaultCombo: defaultCombo)
    }

    private static let hotkeyPrefix = "window."

    /// The same as Rectangle's, so people who know those can use them here. The exceptions are the resizing
    /// keys: without Shift they change only the width.
    private var defaultCombo: KeyCombo {
        let (key, extra) = switch self {
        case .leftHalf: (kVK_LeftArrow, 0)
        case .rightHalf: (kVK_RightArrow, 0)
        case .topHalf: (kVK_UpArrow, 0)
        case .bottomHalf: (kVK_DownArrow, 0)
        case .topLeft: (kVK_ANSI_U, 0)
        case .topRight: (kVK_ANSI_I, 0)
        case .bottomLeft: (kVK_ANSI_J, 0)
        case .bottomRight: (kVK_ANSI_K, 0)
        case .firstThird: (kVK_ANSI_D, 0)
        case .centerThird: (kVK_ANSI_F, 0)
        case .lastThird: (kVK_ANSI_G, 0)
        case .firstTwoThirds: (kVK_ANSI_E, 0)
        case .lastTwoThirds: (kVK_ANSI_T, 0)
        case .maximize: (kVK_Return, 0)
        case .maximizeHeight: (kVK_UpArrow, shiftKey)
        case .center: (kVK_ANSI_C, 0)
        case .wider: (kVK_ANSI_Equal, 0)
        case .narrower: (kVK_ANSI_Minus, 0)
        case .larger: (kVK_ANSI_Equal, shiftKey)
        case .smaller: (kVK_ANSI_Minus, shiftKey)
        case .restore: (kVK_Delete, 0)
        case .nextDisplay: (kVK_RightArrow, cmdKey)
        case .previousDisplay: (kVK_LeftArrow, cmdKey)
        }
        return KeyCombo(keyCode: key, modifiers: controlKey | optionKey | extra)
    }
}
