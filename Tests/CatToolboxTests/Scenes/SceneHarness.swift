import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

@MainActor
final class SceneHarness: SceneHolding, SceneListening, SceneNotifying {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var context: ToolContext {
        .init(
            descriptor: SceneTool.info, root: root, journal: ActivityJournal(directory: root), present: { _ in })
    }
    var receipt: SettingsStore { SettingsStore(file: context.directory.appendingPathComponent("recovery.json")) }
    var now = ContinuousClock.now
    var policy = SceneSettings(
        ac: .init(sleep: 0, display: 0, lowPower: false),
        battery: .init(sleep: 1, display: 10, lowPower: true), globalSleepDisabled: true)
    var readable = true
    var changes = [Bool]()
    var result = SceneWrite.applied
    var pretendWrite = false
    var pending: CheckedContinuation<Void, Never>?
    var waitForWrite = false
    var reads = 0
    var source = ScenePower(source: .ac, percent: 80, charge: .idle, lowPower: false, globalSleepDisabled: true)
    var link = SceneNetwork(outlet: "以太网", wired: true, address: "192.168.10.20", wiredAddress: "192.168.10.20")
    var sample = SceneMetrics(available: 60_000_000_000, pressure: .normal, thermal: .nominal)
    var state = SceneDisplayReading(idle: 0, asleep: false, lidClosed: false, prevented: false, onAC: true)
    var safe = true
    var preflight: () -> Void = {}
    var sends = 0
    var allowSend = true
    var granted = true
    var releasable = true
    var listenerOK = true
    var active = false
    var deadline: ContinuousClock.Instant?
    var requests = 0
    var releases = 0
    var callback: (@MainActor (SceneEvent) -> Void)?
    var access = WatchPermission.allowed
    var asks = 0
    var posts = [String]()
    var manual = 0

    func ensure(until: ContinuousClock.Instant?) -> Bool {
        if !active || until != deadline { requests += 1 }
        active = granted
        deadline = until
        return granted
    }

    func release() -> Bool {
        releases += 1
        if releasable {
            active = false
            deadline = nil
        }
        return releasable
    }

    func start(_ notify: @escaping @MainActor (SceneEvent) -> Void) -> Bool {
        callback = notify
        return listenerOK
    }
    func stop() { callback = nil }
    func permission() async -> WatchPermission { access }
    func request() async -> WatchPermission {
        asks += 1
        return access
    }
    func post(identifier: String, thread: String, title: String, body: String) async throws {
        #expect(thread == "scenes")
        #expect(!body.contains("192.168"))
        posts.append(identifier)
    }

    func read() -> SceneSettings? {
        reads += 1
        return readable ? policy : nil
    }
    func apply(_ restoring: Bool) async -> SceneWrite {
        changes.append(restoring)
        let record = receipt.read(SceneReceipt.self)
        #expect(record?.baseline.ac.lowPower == true)
        #expect(record?.acLowPower == (restoring ? SceneReceipt.Ownership.changed : .preparing))
        if waitForWrite {
            waitForWrite = false
            await withCheckedContinuation { pending = $0 }
        }
        if result == .applied && !pretendWrite {
            policy.ac.lowPower = restoring
            source.lowPower = restoring
        }
        return result
    }
    var io: SceneSettingsIO {
        .init(read: { [self] in await read() }, change: { [self] value in await apply(value) })
    }
    var screen: SceneDisplayIO {
        .init(
            read: { [self] in state },
            remoteSafe: { [self] in
                preflight()
                return safe
            },
            send: { [self] in
                sends += 1
                return allowSend
            })
    }

    func make() -> SceneTool {
        let env = SceneEnvironment(
            settings: io, power: { [self] in source },
            network: { [self] in await link }, metrics: { [self] in await sample },
            events: self, hold: self, screen: screen, notifications: self, now: { [self] in now })
        let tool = SceneTool(context: context, environment: env)
        tool.manualDisplay = { [self] in manual += 1 }
        return tool
    }
    func launch() async throws -> SceneTool {
        let tool = make()
        tool.start()
        tool.setEnabled(true)
        try await wait { tool.phase == .idle && tool.isEnabled && tool.network.wired != nil && self.asks > 0 }
        return tool
    }
    func wait(_ condition: () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(4)) }
        try #require(condition())
    }
    func unplug(_ percent: Int = 80) {
        source.source = .battery
        source.charge = .discharging
        source.percent = percent
        state.onAC = false
        callback?(.power)
    }
    func plug() {
        source.source = .ac
        source.charge = .charging
        state.onAC = true
        callback?(.power)
    }
    func cleanup() {
        pending?.resume()
        pending = nil
        preflight = {}
        try? FileManager.default.removeItem(at: root)
    }
}
