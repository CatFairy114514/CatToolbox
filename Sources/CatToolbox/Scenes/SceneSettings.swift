import Foundation
import ToolboxKit

struct SceneSettings: Codable, Equatable, Sendable {
    struct Supply: Codable, Equatable, Sendable {
        var sleep: Int?
        var display: Int?
        var lowPower: Bool?
    }

    var ac = Supply()
    var battery = Supply()
    var globalSleepDisabled: Bool?

    static func parse(_ output: String) -> Self {
        var result = Self()
        var source: WritableKeyPath<Self, Supply>?
        for line in output.split(whereSeparator: \.isNewline) {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row.hasSuffix(":") {
                switch row {
                case "AC Power:": source = \.ac
                case "Battery Power:": source = \.battery
                default: source = nil
                }
                continue
            }
            let fields = row.split(whereSeparator: \.isWhitespace)
            guard let source, fields.count == 2, let value = Int(fields[1]), value >= 0 else { continue }
            switch fields[0] {
            case "sleep": result[keyPath: source].sleep = value
            case "displaysleep": result[keyPath: source].display = value
            case "lowpowermode" where value <= 1: result[keyPath: source].lowPower = value == 1
            default: break
            }
        }
        return result
    }
}

enum SceneWrite: Sendable, Equatable {
    case applied, unchanged, denied, uncertain
}

struct SceneSettingsIO: Sendable {
    let read: @Sendable () async -> SceneSettings?
    let change: @Sendable (_ restoring: Bool) async -> SceneWrite

    static let system = Self {
        guard let result = await run("/usr/bin/pmset", ["-g", "custom"], timeout: 4), result.status == 0
        else { return nil }
        var settings = SceneSettings.parse(result.output)
        settings.globalSleepDisabled = SceneSensors.rootFlag("SleepDisabled")
        guard settings.ac != .init() || settings.battery != .init() else { return nil }
        return settings
    } change: { restoring in
        guard let result = await run("/usr/bin/osascript", ["-e", script(restoring: restoring)], timeout: 90)
        else { return .uncertain }
        switch (result.status, result.output) {
        case (0, "applied"): return .applied
        case (0, "unchanged"): return .unchanged
        case (0, "denied"): return .denied
        default: return .uncertain
        }
    }

    // Exactly two literal operations. No file contents, credentials or user input enter the script.
    // Recheck AFTER the OS authorization dialog, immediately before changing the AC profile only.
    static func script(restoring: Bool) -> String {
        let expected = restoring ? 0 : 1
        let target = restoring ? 1 : 0
        let prompt = restoring ? "恢复原有的接电低电量模式" : "仅在接电时关闭低电量模式"
        let command =
            "/usr/bin/pmset -g custom | /usr/bin/awk '/^[^[:space:]].*:$/ {ac=($1==\"AC\" && $2==\"Power:\")} ac && $1==\"lowpowermode\" {print $2}'"
        let guarded =
            "if [ \"$(\(command))\" = \(expected) ]; then /usr/bin/pmset -c lowpowermode \(target) >/dev/null && echo applied; else echo unchanged; fi"
        let quoted = guarded.replacingOccurrences(of: "\"", with: "\\\"")
        return """
            try
                return do shell script "\(quoted)" with prompt "Cat 的工具箱 · \(prompt)" with administrator privileges
            on error number -128
                return "denied"
            end try
            """
    }

    private struct Reply: Sendable {
        let status: Int32
        let output: String
    }

    @concurrent private static func run(_ path: String, _ arguments: [String], timeout: Int) async -> Reply? {
        guard !Task.isCancelled else { return nil }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                DispatchQueue.global(qos: .utility).async {
                    guard done.wait(timeout: .now() + .seconds(timeout)) == .success else {
                        if process.isRunning { process.terminate() }
                        return reply.resume(returning: nil)
                    }
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    reply.resume(
                        returning: Reply(
                            status: process.terminationStatus,
                            output: String(decoding: data, as: UTF8.self).trimmingCharacters(
                                in: .whitespacesAndNewlines)))
                }
            }
        } onCancel: {
            // Only the pmset reader or authorization prompt that we started.
            if process.isRunning { process.terminate() }
        }
    }
}

/// The receipt is durable before the first effect. A crashed process loses its IOKit
/// handles automatically. Only the one verified, owned AC preference can require a write.
struct SceneReceipt: Codable, Equatable, Sendable {
    enum Ownership: String, Codable { case untouched, preparing, changed, relinquished }
    let profileID: String
    let baseline: SceneSettings
    let created: Date
    var acLowPower = Ownership.untouched

    var valid: Bool {
        switch acLowPower {
        case .preparing, .changed: baseline.ac.lowPower == true
        default: true
        }
    }
}

@MainActor
@Observable
final class SceneRecovery {
    private let store: SettingsStore
    private let io: SceneSettingsIO
    private(set) var receipt: SceneReceipt?
    private(set) var problem: String?
    private(set) var invalid = false
    private(set) var settings: SceneSettings?
    private(set) var writing = false
    var pending: Bool { receipt != nil || invalid }

    init(directory: URL, io: SceneSettingsIO) {
        store = SettingsStore(file: directory.appendingPathComponent("recovery.json"))
        self.io = io
    }

    func load() {
        guard FileManager.default.fileExists(atPath: store.file.path) else { return }
        guard let existing = store.read(SceneReceipt.self), existing.valid else {
            invalid = true
            problem = "恢复记录无法读取，已阻止覆盖。请在电池设置中核对接电低电量模式。"
            return
        }
        receipt = existing
    }

    func prepare(for profile: SceneProfile) async -> Bool {
        guard !pending else { return false }
        problem = nil
        guard let snapshot = await io.read() else {
            problem = "无法读取原有电源设置，未开启情景。请重试。"
            return false
        }
        settings = snapshot
        return save(SceneReceipt(profileID: profile.id, baseline: snapshot, created: .now))
    }

    @discardableResult
    private func save(_ next: SceneReceipt) -> Bool {
        do {
            try store.write(next)
            receipt = next
            return true
        } catch {
            problem = "无法保存恢复记录。请检查磁盘空间和文件权限。"
            return false
        }
    }

    /// A new user decision ends ownership for the whole session, even if they
    /// later choose our old value again. Never enforce a preference in a loop.
    func observe(_ current: SceneSettings) {
        settings = current
        guard !writing, var record = receipt, record.acLowPower == .changed,
            current.ac.lowPower == true
        else { return }
        record.acLowPower = .relinquished
        receipt = record
        save(record)
    }

    func applyNormalPower() async {
        guard !writing, var record = receipt, record.acLowPower == .untouched,
            record.baseline.ac.lowPower == true
        else { return }
        writing = true
        defer { writing = false }
        guard let before = await io.read(), !Task.isCancelled, before.ac.lowPower == true else {
            problem = "接电低电量模式已变化或不可读，保留当前值。"
            return
        }
        record.acLowPower = .preparing
        guard save(record) else { return }
        let result = await io.change(false)
        settings = await io.read()
        switch result {
        case .applied:
            if settings?.ac.lowPower == false {
                record.acLowPower = .changed
            } else if settings?.ac.lowPower == true {
                record.acLowPower = .relinquished
                problem = "接电低电量模式仍开启，未能切换到正常性能。"
            } else {
                problem = "无法验证接电低电量模式，已保留待核对记录。"
            }
        case .denied, .unchanged:
            record.acLowPower = .relinquished
            problem = result == .denied ? "未获授权，接电性能设置未更改。" : "接电配置已变化，未写入。"
        case .uncertain:
            problem = "未能确认接电设置写入结果，请核对电池设置。"
        }
        receipt = record
        save(record)
    }

    /// Background startup may reconcile reads, but never launches an admin prompt.
    func finish(allowPrompt: Bool) async {
        guard !invalid, !writing, let record = receipt else { return }
        problem = nil
        if record.acLowPower == .changed || record.acLowPower == .preparing {
            writing = true
            defer { writing = false }
            settings = await io.read()
            guard let current = settings?.ac.lowPower else {
                problem = "无法核对原值，恢复记录已保留。"
                return
            }
            if !current {
                guard record.acLowPower == .changed else {
                    problem = "上次写入未确认。请在电池设置核对接电低电量模式，原值为开启。"
                    return
                }
                guard allowPrompt else {
                    problem = "上次退出时未完成恢复。请点击「恢复原有系统设置」。"
                    return
                }
                _ = await io.change(true)
                settings = await io.read()
                guard settings?.ac.lowPower == record.baseline.ac.lowPower else {
                    problem = "接电低电量模式未确认恢复，记录已保留，请重试。"
                    return
                }
            }
        }
        clear()
    }

    /// Explicitly keep the current system setting after manual inspection.
    func clear() {
        guard !writing else { return }
        do {
            if FileManager.default.fileExists(atPath: store.file.path) {
                try FileManager.default.removeItem(at: store.file)
            }
            receipt = nil
            problem = nil
            invalid = false
        } catch { problem = "无法清除恢复记录，请检查文件权限后重试。" }
    }

    #if DEBUG
        /// In-memory illustration only. Never create or delete a file in a preview.
        func previewInterruption(_ pending: Bool) {
            guard var snapshot = settings else { return }
            snapshot.ac.lowPower = true
            receipt =
                pending
                ? SceneReceipt(profileID: "mc", baseline: snapshot, created: .now, acLowPower: .changed) : nil
            problem = pending ? "上次退出时未完成恢复。请点击「恢复原有系统设置」。" : nil
        }
    #endif
}
