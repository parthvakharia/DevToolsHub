import Core
import SwiftUI

struct MainView: View {
    @Bindable var model: AppModel
    @State private var search = ""

    private var matches: [Tool] { Tool.all.filter { $0.matches(search) } }

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selection) {
                ForEach(Tool.Category.allCases, id: \.self) { category in
                    let tools = matches.filter { $0.category == category }
                    if !tools.isEmpty {
                        Section(category.rawValue) {
                            ForEach(tools) { tool in
                                Label(tool.name, systemImage: tool.symbol).tag(SidebarItem.tool(tool.id))
                            }
                        }
                    }
                }
                if search.isEmpty {
                    Section("Settings") {
                        Label("General", systemImage: "gearshape").tag(SidebarItem.general)
                        Label("Shortcuts", systemImage: "keyboard").tag(SidebarItem.shortcuts)
                        Label("Permissions", systemImage: "hand.raised").tag(SidebarItem.permissions)
                        Label("About", systemImage: "info.circle").tag(SidebarItem.about)
                    }
                }
            }
            .overlay {
                if matches.isEmpty { ContentUnavailableView.search(text: search) }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search tools")
            .onSubmit(of: .search) {
                if let first = matches.first { model.selection = .tool(first.id) }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
        } detail: {
            detail
        }
        .frame(minWidth: 680, minHeight: 420)
    }

    @ViewBuilder private var detail: some View {
        switch model.selection {
        case .tool(let id):
            if let tool = Tool.all.first(where: { $0.id == id }) {
                toolView(tool)
            }
        case .general: GeneralSettingsView(model: model)
        case .shortcuts: ShortcutSettingsView(hotkeys: model.hotkeys)
        case .permissions: PermissionSettingsView(permissions: model.permissions)
        case .about: AboutView(updates: model.updates)
        case nil: ContentUnavailableView("Choose a tool", systemImage: "wrench.and.screwdriver")
        }
    }
}

extension MainView {
    @ViewBuilder private func toolView(_ tool: Tool) -> some View {
        switch tool.id {
        case "jwt": JWTView(model: model.jwt)
        case "base64": Base64View(model: model.base64)
        case "uuid": UUIDView(model: model.uuid)
        case "password": PasswordView(model: model.password)
        case "formatter": FormatterView(model: model.formatter)
        case "diff": DiffView(model: model.diff)
        case "timestamp": TimestampView(model: model.timestamp)
        case "regex": RegexView(model: model.regex)
        case "hash": HashView(model: model.hash)
        case "url": URLView(model: model.url)
        case "cron": CronView(model: model.cron)
        case "color": ColorView(model: model.color)
        case "text": TextToolView(model: model.text)
        case "qr": QRView(model: model.qr)
        case "ports": PortsView(model: model.ports)
        case "clipboard": ClipboardView(controller: model.clipboard, hotkeys: model.hotkeys)
        case "switcher":
            SwitcherView(controller: model.switcher, hotkeys: model.hotkeys, permissions: model.permissions)
        case "windows":
            WindowManagementView(
                controller: model.windowManagement, hotkeys: model.hotkeys, permissions: model.permissions)
        case "links": LinksView(links: model.links)
        case "awake": KeepAwakeView(awake: model.keepAwake, hotkeys: model.hotkeys)
        case "spaces": SpacesView(
            spaces: model.spaces, permissions: model.permissions, preview: model.previewSpaceName,
            onPermissionChange: model.missionControlNames.update)
        default: EmptyView()
        }
    }
}
