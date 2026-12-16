import Darwin
import Foundation

/// This directory and the lock/claim formats are intentionally compatible with UU-Unic 1.
final class SwitchStore {
    let root: URL
    let preferences: URL
    var binding: URL { root.appendingPathComponent("binding") }
    var claim: URL { root.appendingPathComponent("paused-revision") }
    var holdFile: URL { preferences.appendingPathComponent("manual-pause.json") }
    private var fd: Int32 = -1
    init(root: URL, preferences: URL) {
        self.root = root
        self.preferences = preferences
    }
    deinit { unlock() }
    func acquire() throws {
        guard fd < 0 else { return }
        do {
            for folder in [root, preferences] {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
        } catch { throw BridgeIssue.badStorage }
        let d = open(root.appendingPathComponent("switch.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard d >= 0 else { throw BridgeIssue.badStorage }
        guard flock(d, LOCK_EX | LOCK_NB) == 0 else {
            close(d)
            throw BridgeIssue.differentOwner
        }
        fd = d
    }
    func unlock() {
        if fd >= 0 {
            flock(fd, LOCK_UN)
            close(fd)
            fd = -1
        }
    }
    func contains(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }
    func string(_ file: URL) throws -> String? {
        guard contains(file) else { return nil }
        do {
            return try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch { throw BridgeIssue.badStorage }
    }
    func save(_ value: String?, to file: URL) throws {
        guard fd >= 0 else { throw BridgeIssue.differentOwner }
        do {
            if let value {
                try value.write(to: file, atomically: true, encoding: .utf8)
            } else if contains(file) {
                try FileManager.default.removeItem(at: file)
            }
        } catch { throw BridgeIssue.badStorage }
    }
    func getHold() throws -> ManualPause {
        guard contains(holdFile) else { return .none }
        do { return try JSONDecoder().decode(ManualPause.self, from: Data(contentsOf: holdFile)) } catch {
            throw BridgeIssue.badStorage
        }
    }
    func setHold(_ pause: ManualPause) throws {
        if pause == .none {
            try save(nil, to: holdFile)
            return
        }
        try save(String(decoding: JSONEncoder().encode(pause), as: UTF8.self), to: holdFile)
    }
}
