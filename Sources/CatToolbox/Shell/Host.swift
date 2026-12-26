import AppKit
import Foundation
import Observation
import ServiceManagement
import SwiftUI
import ToolboxKit

enum Destination: Hashable {
    case dashboard
    case tool(String)
    case settings
    case activity
}

enum InterfaceStyle: String, CaseIterable, Codable {
    case system = "跟随系统"
    case light = "浅色"
    case dark = "深色"
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct Preferences: Codable, Equatable {
    var theme = InterfaceStyle.system
    var animate = true
    var arrangement: ToolArrangement?
    var hideProcesses: Bool?
}

@MainActor
@Observable
final class LaunchPreference {
    private(set) var enabled = false
    private(set) var hint: String?
    private let preview: Bool
    private(set) var needsApproval = false

    init(preview: Bool) {
        self.preview = preview
        if preview { enabled = true } else { refresh() }
    }
    func refresh() {
        guard !preview else { return }
        let status = SMAppService.mainApp.status
        enabled = status == .enabled
        needsApproval = status == .requiresApproval
        if enabled { hint = nil }
        if needsApproval { hint = "此登录项已在系统设置中停用。" }
    }
    func set(_ value: Bool) {
        if preview {
            enabled = value
            return
        }
        refresh()
        if enabled == value && !needsApproval { return }
        do {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            hint = nil
        } catch {
            hint = "未能更改登录项，请查看系统设置。"
        }
        refresh()
    }
}

@MainActor
@Observable
final class Host {
    static let name = "Cat的工具箱"
    let directory: URL
    let journal: ActivityJournal
    let login: LaunchPreference
    let store: SettingsStore
    let preview: Bool
    let dashboard: DashboardModel
    var previewingSystem: Bool { preview && !dashboard.preview }
    #if DEBUG
        var fixtureReduceMotion = false
    #endif
    func motionEnabled(visible: Bool, reduce: Bool, still: Bool) -> Bool {
        var reduced = reduce
        #if DEBUG
            if preview && fixtureReduceMotion { reduced = true }
        #endif
        return Motion.allowed(visible: visible, enabled: preferences.animate, reduce: reduced, still: still)
    }
    private(set) var preferences: Preferences
    var inspecting = false
    var searchText = ""
    var searchRequests = 0
    var settingsFocus: SettingsFocus?
    var past: [ToolboxRoute] = []
    var future: [ToolboxRoute] = []
    @ObservationIgnored var browsingHistory = false
    @ObservationIgnored var openMonitor: () -> Void = {}
    @ObservationIgnored var resizeMonitor: () -> Void = {}
    var monitorFillsDesktop = false
    var monitorFullScreen = false

    var destination: Destination = .dashboard {
        didSet {
            if destination != oldValue {
                if !browsingHistory {
                    remember(route(for: oldValue))
                }
                inspecting = false
                searchText = ""
                settingsFocus = nil
            }
            if destination != .activity { activitySource = "" }
            syncDashboard()
        }
    }
    var activitySource = ""
    func openActivity(source: String) {
        activitySource = registry.module(source) == nil ? "" : source
        destination = .activity
    }
    var monitorVisible = false {
        didSet { syncDashboard() }
    }
    var windowVisible = false {
        didSet { syncDashboard() }
    }
    var popoverVisible = false {
        didSet {
            if !popoverVisible { expandedQuickTool = nil }
            syncDashboard()
        }
    }
    /// Transient disclosure, never part of the saved order or the tool's settings.
    var expandedQuickTool: String?
    #if DEBUG
        @ObservationIgnored var fixtureSidebarFrames = [String: CGRect]()
        @ObservationIgnored var fixtureSidebarHeight: CGFloat = 0
        @ObservationIgnored var fixturePinnedTime: Date?
        @ObservationIgnored var testedPanelID: UUID?
        @ObservationIgnored var buildingPanelID: UUID?
        @ObservationIgnored var controlFrames: [String: CGRect] = [:]
        @ObservationIgnored var monitorBounds: ((CGRect) -> Void)?
    #endif
    private(set) var registry: ToolRegistry!
    var settingsFailed = false
    var screenOffProblem: String?
    @ObservationIgnored var turnOffDisplay: () -> Void = {}
    @ObservationIgnored var show: (Destination?) -> Void = { _ in }
    @ObservationIgnored var shouldQuit: () -> Void = {}
    @ObservationIgnored var didChangeAppearance: () -> Void = {}
    @ObservationIgnored var didChangeLayout: () -> Void = {}

    init(directory: URL, mock: String? = nil, dashboard: DashboardModel? = nil) {
        self.directory = directory
        preview = mock != nil
        self.dashboard = dashboard ?? DashboardModel.make(mock: mock)
        journal = ActivityJournal(directory: directory)
        store = SettingsStore(file: directory.appendingPathComponent("appearance.json"))
        preferences = store.read(Preferences.self) ?? Preferences()
        login = LaunchPreference(preview: mock != nil)
        self.dashboard.setNamesHidden(preferences.hideProcesses ?? false)
        var modules = Self.registrations
        #if DEBUG
            if let mock, mock == "many" || mock == "few" {
                modules += (1...(mock == "many" ? 12 : 2)).map { ExampleModule.registration(index: $0) }
            } else if mock == "long" {
                modules.append(ExampleModule.registration(index: 1, name: "示例工具 · 图像与文档自动归档及重复文件整理"))
            }
        #endif
        registry = ToolRegistry(registrations: modules, root: directory, journal: journal) { [weak self] id in
            self?.show(.tool(id))
        }
        let campus = registry.module(CampusTool.info.id) as? CampusTool
        let network = registry.module(NetworkTool.info.id) as? NetworkTool
        campus?.diagnostics = network
        network?.campus = campus
        let scenes = registry.module(SceneTool.info.id) as? SceneTool
        scenes?.manualDisplay = { [weak self] in self?.turnOffDisplay() }
        #if DEBUG
            if let mock {
                campus?.loadFixture(mock)
                network?.loadFixture(mock == "remote-server" ? "scenes" : mock)
                (registry.module(AwakeTool.info.id) as? AwakeTool)?.loadFixture(mock)
                (registry.module(ResourceWatchTool.info.id) as? ResourceWatchTool)?.loadFixture(mock)
                (registry.module("clipboard") as? ClipboardTool)?.loadFixture(
                    mock == "remote-server" ? "controlled" : mock)
                scenes?.loadFixture(mock == "remote-server" ? "scenes" : mock)
                if mock.hasPrefix("controls") || mock.hasPrefix("scenes"),
                    let index = registry.layout.order.firstIndex(of: CampusTool.info.id)
                {
                    if mock.hasPrefix("controls") { registry.setPinned(SceneTool.info.id, false) }
                    registry.move(from: IndexSet(integer: index), to: registry.layout.order.count - 1)
                    if mock == "controls-expanded" { expandedQuickTool = ClipboardTool.info.id }
                }
                if mock == "empty" {
                    for module in registry.quickModules { registry.setPinned(module.descriptor.id, false) }
                }
                journal.append(message: "工具箱已启动。")
                journal.append(source: "clipboard", title: "剪贴板切换", message: "已开启远控时自动切换。", kind: .setting)
            }
        #endif
    }

    var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
    }

    private func syncDashboard() {
        // Both presentations use the same task, interval, pause state and delta baseline.
        let full = monitorVisible || (windowVisible && destination == .dashboard)
        dashboard.setVisible(popoverVisible || full, full: full)
        let sceneID = SceneTool.info.id
        (registry?.module(sceneID) as? SceneTool)?.visible(
            detail: windowVisible && destination == .tool(sceneID),
            quick: popoverVisible && registry.layout.visible.contains(sceneID))
    }

    func refreshPresentation() {
        guard destination != .dashboard else { return }
        // Bringing a read-only diagnosis to the front must not kick off an authentication attempt.
        let watching = destination == .tool(ResourceWatchTool.info.id)
        let passive =
            destination == .tool(NetworkTool.info.id) || watching || destination == .tool(SceneTool.info.id)
        let skip = passive ? CampusTool.info.id : nil
        if watching { (registry.module(ResourceWatchTool.info.id) as? ResourceWatchTool)?.checkPermission() }
        registry.refresh(.presentation, excluding: skip)
    }

    func start() {
        guard !preview else { return }
        let marker = directory.appendingPathComponent("installed")
        if !FileManager.default.fileExists(atPath: marker.path) {
            if !login.needsApproval && !login.enabled { login.set(true) }
            try? FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if login.enabled || login.needsApproval { try? Data("1".utf8).write(to: marker, options: .atomic) }
        }
        journal.append(message: "工具箱已启动。")
        registry.start()
    }
    func setAppearance(_ value: InterfaceStyle) {
        preferences.theme = value
        persist()
        didChangeAppearance()
    }
    func setArrangement(_ value: ToolArrangement) {
        guard value != arrangement else { return }
        preferences.arrangement = value
        expandedQuickTool = nil
        persist()
        didChangeLayout()
    }
    func setProcessPrivacy(_ hide: Bool) {
        dashboard.setNamesHidden(hide)
        preferences.hideProcesses = hide
        persist()
    }
    func setAnimate(_ value: Bool) {
        preferences.animate = value
        persist()
    }
    func togglePin(_ id: String, value: Bool) {
        if !value && expandedQuickTool == id { expandedQuickTool = nil }
        registry.setPinned(id, value)
        if id == SceneTool.info.id { syncDashboard() }
        didChangeLayout()
    }
    func setLogin(_ value: Bool) {
        login.set(value)
        journal.append(
            message: login.hint ?? (login.enabled ? "已开启登录自启动。" : "已关闭登录自启动。"),
            kind: login.hint == nil ? .setting : .warning)
    }
    private func persist() {
        do {
            try store.write(preferences)
            settingsFailed = false
        } catch {
            settingsFailed = true
            journal.append(message: "未能保存外观设置。", kind: .warning)
        }
    }
}
