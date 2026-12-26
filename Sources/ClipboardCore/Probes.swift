import Darwin
import Foundation
import IOKit.pwr_mgt

extension RemoteState {
    /// Read the local host assertion directly, independently of clipboard rules
    /// and outbound device / assistance sessions. No CLI or Unic requests.
    package static func uuInbound() -> Connection {
        RemoteProbe().hostState(requireKnownOwner: true)
    }

    /// A fresh observation even when automatic clipboard switching is off.
    /// This path never touches Unic or a saved pause receipt.
    @concurrent package static func safeToDim(uu: ProcessState) async -> Bool {
        let probe = RemoteProbe()
        let state = probe.current(uu: uu)
        // A control session can begin while the two outbound queries run.
        return state.allowsDisplaySleep(latestHost: probe.hostState(requireKnownOwner: true))
    }

    func allowsDisplaySleep(latestHost: Connection) -> Bool {
        !inSession && !uncertain && latestHost == .idle
    }

    /// Read-only preflight for swapping the installed app. Never acquire the switch lock,
    /// consume a receipt, or ask Unic to change a channel.
    package static func updateIdle(uu: ProcessState, support: URL) -> Bool {
        RemoteProbe().current(uu: uu).allowsUpdate(support: support)
    }

    func allowsUpdate(support: URL) -> Bool {
        guard !inSession, !uncertain else { return false }
        let store = SwitchStore(
            root: support.appendingPathComponent("UU-Unic"),
            preferences: support.appendingPathComponent("CatToolbox/Tools/clipboard"))
        return !store.contains(store.claim) && !store.contains(store.holdFile)
    }
}

struct RemoteProbe {
    let cli: Command
    init(cli: String = "/Applications/UURemote.app/Contents/Helpers/uuyc-cli") {
        self.cli = Command(cli, timeout: 1.8)
    }
    static func isUUAssertion(process: String, kind: String, level: Int, label: String) -> Bool {
        guard kind == "PreventUserIdleDisplaySleep", level > 0 else { return false }
        return process == "UURemoteServer" || (process == "UURemote" && label == "UURemote Disable Display Sleep")
    }
    /// UURemoteServer holds a display sleep assertion while the Mac is being controlled.
    /// A running service by itself, or the CFNetwork storage assertion, is not a session.
    func hostState(requireKnownOwner: Bool = false) -> Connection {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess,
            let table = raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return .unknown }
        for (pid, assertions) in table {
            let relevant = assertions.filter { $0["AssertType"] as? String == "PreventUserIdleDisplaySleep" }
            guard !relevant.isEmpty else { continue }
            var name = [UInt8](repeating: 0, count: 128)
            let count = name.withUnsafeMutableBytes { buf in
                proc_name(pid.int32Value, buf.baseAddress!, UInt32(buf.count))
            }
            guard count > 0 else {
                if requireKnownOwner { return .unknown }
                continue
            }
            let owner = String(decoding: name.prefix(Int(count)), as: UTF8.self)
            for item in relevant {
                if Self.isUUAssertion(
                    process: owner, kind: item["AssertType"] as? String ?? "",
                    level: (item["AssertLevel"] as? NSNumber)?.intValue ?? 0,
                    label: item["AssertName"] as? String ?? "")
                {
                    return .active
                }
            }
        }
        return .idle
    }
    struct Response: Decodable {
        struct Payload: Decodable {
            struct Item: Decodable {
                var connected: Bool?
                var state: String?
                var status: String?
                var active: Bool {
                    if let connected { return connected }
                    let phase = (state ?? status ?? "").lowercased()
                    return ![
                        "idle", "disconnected", "ended", "failed", "closed", "cancelled", "canceled", "inactive",
                    ].contains(phase)
                }
            }
            var hasActiveConnections: Bool?
            var items: [Item]?
            var total: Int?
        }
        let success: Bool
        let data: Payload?
        var devices: Connection {
            guard success, let active = data?.hasActiveConnections else { return .unknown }
            return active ? .active : .idle
        }
        var assistance: Connection {
            guard success, let data else { return .unknown }
            if let entries = data.items {
                return entries.contains(where: \.active) ? .active : .idle
            }
            return data.total == 0 ? .idle : .unknown
        }
    }
    func current(uu: ProcessState) -> RemoteState {
        let host = hostState()
        guard uu == .running else {
            return RemoteState(outbound: .idle, inbound: host, installed: uu != .missing, running: false)
        }
        let device = (try? cli.value(Response.self, ["device", "status"]))?.devices ?? .unknown
        if device == .active { return RemoteState(outbound: .active, inbound: host) }
        let assist = (try? cli.value(Response.self, ["assist", "status"]))?.assistance ?? .unknown
        let outcome: Connection =
            assist == .active ? .active : (device == .idle && assist == .idle ? .idle : .unknown)
        return RemoteState(outbound: outcome, inbound: host)
    }
}

struct UnicClient {
    let cli: Command
    init(path: String = "/Applications/UniClipboard.app/Contents/MacOS/unic") {
        cli = Command(path)
    }
    struct Status: Decodable { let running: Bool }
    struct Devices: Decodable {
        struct Peer: Decodable {
            struct Info: Decodable { let os: String? }
            struct Binding: Decodable {
                struct Policy: Decodable { let text: String? }
                let id: String
                let revision: Int
                let state: String
                let connection: String?
                let syncEnabled: Bool
                let policy: Policy?
                private enum CodingKeys: String, CodingKey {
                    case id, revision, state, connection, policy
                    case syncEnabled = "sync_enabled"
                }
            }
            let name: String?
            let reportedName: String?
            let deviceInfo: Info?
            let connected: Bool?
            let bindings: [Binding]?
            private enum CodingKeys: String, CodingKey {
                case name, connected, bindings
                case reportedName = "reported_name"
                case deviceInfo = "device_info"
            }
        }
        let peers: [Peer]?
        var choices: [Link] {
            (peers ?? []).filter { $0.deviceInfo?.os?.lowercased() == "windows" }.flatMap { p -> [Link] in
                let display =
                    [p.name, p.reportedName].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first(where: { !$0.isEmpty }) ?? "Windows"
                return (p.bindings ?? []).filter { $0.state == "authorized" }.map { path in
                    Link(
                        id: path.id, device: String(display.prefix(80)), revision: path.revision,
                        enabled: path.syncEnabled,
                        online: path.connection.map { $0 == "connected" } ?? p.connected ?? false,
                        textSync: !["none", "disabled", "off"].contains(path.policy?.text ?? "bidirectional"))
                }
            }
        }
    }
    struct Config: Decodable {
        struct Values: Decodable {
            struct Flags: Decodable {
                let enabled: Bool
                let automatic: Bool
            }
            let sync: Flags
        }
        let config: Values
    }
    func readState() throws -> ([Link], SyncConfiguration) {
        guard FileManager.default.isExecutableFile(atPath: cli.executable.path) else {
            throw BridgeIssue.unicMissing
        }
        guard let status = try? cli.value(Status.self, ["daemon", "status"]), status.running else {
            throw BridgeIssue.unicNotRunning
        }
        let devices = try cli.value(Devices.self, ["device", "list"])
        let flags = try cli.value(Config.self, ["config"]).config.sync
        return (devices.choices, SyncConfiguration(enabled: flags.enabled, automatic: flags.automatic))
    }
    func setEnabled(_ enabled: Bool, link: Link) throws -> [Link] {
        _ = try cli.call(["device", "path", enabled ? "resume" : "pause", link.id, String(link.revision)])
        return try cli.value(Devices.self, ["device", "list"]).choices
    }
}
