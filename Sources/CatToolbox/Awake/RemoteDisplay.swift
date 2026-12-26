import Foundation
import Observation
import ToolboxKit
import UUDisplay

@MainActor
protocol RemoteDisplayWatching: AnyObject {
    func start(_ update: @escaping UUDisplayMonitor.Update)
    func stop()
}

extension UUDisplayMonitor: RemoteDisplayWatching {}

@MainActor @Observable
final class RemoteDisplay {
    private struct Options: Codable { let enabled: Bool }

    private let context: ToolContext
    private let store: SettingsStore
    private let monitor: (any RemoteDisplayWatching)?
    private(set) var enabled: Bool
    private(set) var status: UUDisplayStatus = .idle
    private(set) var problem: String?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var preview = false

    init(context: ToolContext, monitor: (any RemoteDisplayWatching)?) {
        self.context = context
        self.monitor = monitor
        store = SettingsStore(file: context.directory.appendingPathComponent("uu-display.json"))
        if let options = store.read(Options.self) {
            enabled = options.enabled
        } else if FileManager.default.fileExists(atPath: store.file.path) {
            enabled = false
            problem = "无法读取 UU 镜像设置，已暂停。重新打开开关可保存设置。"
        } else {
            enabled = true
        }
    }

    var note: String? {
        if let problem { return problem }
        return enabled ? status.text : nil
    }

    var warning: Bool { problem != nil || (enabled && status.warning) }

    func start() {
        guard !started, !preview else { return }
        started = true
        if enabled { listen() }
    }

    private func listen() {
        monitor?.start { [weak self] value in
            guard let self, self.started, self.enabled, value != self.status else { return }
            self.status = value
            if value.ready || value.warning {
                self.context.record("UU 远程 · " + value.text, kind: value.warning ? .warning : .info)
            }
        }
    }

    func setEnabled(_ value: Bool) {
        guard value != enabled, started || preview else { return }
        if preview {
            enabled = value
            return
        }
        problem = nil
        if !value {
            enabled = false
            monitor?.stop()
            status = .idle
        }
        do {
            try store.write(Options(enabled: value))
        } catch {
            problem = value ? "无法保存设置，UU 自动镜像未开启。" : "本次已关闭，但未能保存。重启后请检查开关。"
            context.record(problem ?? "UU 镜像设置未保存。", kind: .warning)
            return
        }
        enabled = value
        context.record(value ? "已开启 UU 被控时自动镜像。" : "已关闭 UU 自动镜像，保留当前布局。", kind: .setting)
        if value { listen() }
    }

    func stop() {
        guard started else { return }
        started = false
        if enabled { monitor?.stop() }
        status = .idle
    }

    #if DEBUG
        func loadFixture(_ fixture: String) {
            guard !started else { return }
            preview = true
            enabled = true
            status = fixture == "remote-server" ? .primary : (fixture == "controlled" ? .mirrored : .idle)
        }
    #endif
}
