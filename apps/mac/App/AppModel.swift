import AppKit
import Awake
import Carbon.HIToolbox
import Core
import Observation
import ServiceManagement
import Spaces
import Windows

/// What is selected in the sidebar.
enum SidebarItem: Hashable {
    case tool(String)
    case general
    case shortcuts
    case permissions
    case about
}

/// State shared by the window, menu bar item and shortcuts.
@MainActor
@Observable
final class AppModel {
    static let openHub = HotkeyAction(
        id: "openHub", title: "Show or hide DevTools Hub",
        defaultCombo: KeyCombo(keyCode: kVK_ANSI_D, modifiers: controlKey | optionKey | cmdKey))

    static let clipboardHistory = HotkeyAction(
        id: "clipboardHistory", title: "Show clipboard history",
        defaultCombo: KeyCombo(keyCode: kVK_ANSI_V, modifiers: optionKey | cmdKey))

    static let keepAwake = HotkeyAction(id: "keepAwake", title: "Turn Keep Awake on or off", defaultCombo: nil)

    static let generalHotkeys = [openHub, commandPalette, clipboardHistory, keepAwake]

    var selection: SidebarItem? = .tool(Tool.all[0].id)
    /// Keeps the app in the Dock and ⌘Tab when its window is closed.
    var staysInDock = UserDefaults.standard.bool(forKey: "staysInDock") {
        didSet {
            UserDefaults.standard.set(staysInDock, forKey: "staysInDock")
            onStaysInDockChange()
        }
    }
    @ObservationIgnored var onStaysInDockChange: () -> Void = {}

    let permissions = PermissionCenter()
    let updates = UpdateChecker(current: AppInfo.version, repository: AppInfo.repository)
    let clipboard = ClipboardController()
    let switcher = SwitcherController()
    let windowManagement = WindowManagementController()
    let links = LinkController()
    let keepAwake = KeepAwake(power: SystemPowerAssertion(), isRunning: {
        !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
    })

    @ObservationIgnored let spaceOverlay = SpaceOverlayController()
    @ObservationIgnored let spaceRename = SpaceRenamePanel()
    let spaces = SpaceNames(reader: SystemSpaceReader())
    @ObservationIgnored private(set) lazy var missionControlNames = MissionControlNames(spaces: spaces)

    // Kept here so what you typed is still there after switching tools. Never saved to disk.
    let jwt = JWTModel()
    let base64 = Base64Model()
    let uuid = UUIDModel()
    let password = PasswordModel()
    let formatter = FormatterModel()
    let diff = DiffModel()
    let timestamp = TimestampModel()
    let regex = RegexModel()
    let hash = HashModel()
    let url = URLModel()
    let cron = CronModel()
    let color = ColorModel()
    let text = TextToolModel()
    let qr = QRModel()
    let ports = PortsModel()

    private(set) var hotkeys: HotkeyCenter!
    @ObservationIgnored var onHotkey: (String) -> Void = { _ in }

    init() {
        var disabled: Set<String> = []
        if !clipboard.isEnabled { disabled.insert(Self.clipboardHistory.id) }
        if !switcher.isActive { disabled.formUnion(SwitcherScope.hotkeys.map(\.id)) }
        if !windowManagement.isEnabled { disabled.formUnion(WindowAction.hotkeys.map(\.id)) }
        hotkeys = HotkeyCenter(
            actions: Self.generalHotkeys + SwitcherScope.hotkeys + WindowAction.hotkeys,
            registrar: CarbonHotkeyRegistrar(), disabled: disabled
        ) { [weak self] id in self?.onHotkey(id) }
        permissions.reopen = Reopen.now
        clipboard.onEnabledChange = { [weak self] in self?.hotkeys.setEnabled($0, for: Self.clipboardHistory) }
        switcher.onActiveChange = { [weak self] isActive in
            for action in SwitcherScope.hotkeys { self?.hotkeys.setEnabled(isActive, for: action) }
        }
        switcher.onEnabledChange = { [weak self] isEnabled in
            if isEnabled { self?.permissions.requestIfMissing(.accessibility) }
        }
        windowManagement.onEnabledChange = { [weak self] isEnabled in
            for action in WindowAction.hotkeys { self?.hotkeys.setEnabled(isEnabled, for: action) }
            if isEnabled { self?.permissions.requestIfMissing(.accessibility) }
        }
        spaces.onMissionControlChange = { [weak self] in
            guard let self else { return }
            if spaces.showsInMissionControl { permissions.requestIfMissing(.accessibility) }
            missionControlNames.update()
        }
    }

    /// Permissions used by features that are on. Leaves out Screen Recording, since previews are optional.
    var neededPermissions: Set<Permission> {
        let namesSpaces = spaces.showsInMissionControl
        return clipboard.isEnabled || switcher.isEnabled || windowManagement.isEnabled || namesSpaces ? [.accessibility] : []
    }
}

/// Opens the app at login. macOS stores this setting, so we always read it back from there.
@MainActor
@Observable
final class LoginItem {
    private(set) var status = SMAppService.mainApp.status
    private(set) var errorMessage: String?

    var isOn: Bool { status == .enabled || status == .requiresApproval }

    func set(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    func refresh() { status = SMAppService.mainApp.status }
}
