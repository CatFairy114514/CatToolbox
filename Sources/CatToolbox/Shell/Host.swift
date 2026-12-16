import AppKit
import Foundation
import Observation
import ServiceManagement
import SwiftUI
import ToolboxKit

enum Destination: Hashable {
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
    private(set) var preferences: Preferences
    var destination: Destination = .settings
    var windowVisible = false
    var popoverVisible = false
    private(set) var registry: ToolRegistry!
    var settingsFailed = false
    @ObservationIgnored var show: (Destination?) -> Void = { _ in }
    @ObservationIgnored var shouldQuit: () -> Void = {}
    @ObservationIgnored var didChangeAppearance: () -> Void = {}
    @ObservationIgnored var didChangeLayout: () -> Void = {}

    init(directory: URL, mock: String? = nil) {
        self.directory = directory
        preview = mock != nil
        journal = ActivityJournal(directory: directory)
        store = SettingsStore(file: directory.appendingPathComponent("appearance.json"))
        preferences = store.read(Preferences.self) ?? Preferences()
        login = LaunchPreference(preview: mock != nil)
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
        if let first = registry.modules.first { destination = .tool(first.descriptor.id) }
        #if DEBUG
            if let mock {
                (registry.module("clipboard") as? ClipboardTool)?.loadFixture(mock)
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
    func setAnimate(_ value: Bool) {
        preferences.animate = value
        persist()
    }
    func togglePin(_ id: String, value: Bool) {
        registry.setPinned(id, value)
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
