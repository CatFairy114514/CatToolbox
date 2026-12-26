import Foundation
import Testing
import ToolboxKit

@testable import CatToolbox

struct SceneMonitoringTests {
    @Test func triggersOnEdgesOnlyAndRequiresThreeMinutesOfContinuousPressure() {
        let zero = ContinuousClock.now
        var risks = SceneRisks()
        var reading = SceneMetrics(available: 20_000_000_000, pressure: .warning, thermal: .fair)
        #expect(risks.update(reading, at: zero).isEmpty)
        reading.pressure = .critical
        reading.available = 19_999_999_999
        reading.thermal = .serious
        #expect(risks.update(reading, at: zero.advanced(by: .seconds(179))) == [.disk, .heat])
        #expect(risks.update(reading, at: zero.advanced(by: .seconds(180))) == [.memory])
        #expect(risks.update(reading, at: zero.advanced(by: .seconds(181))).isEmpty)
        #expect(risks.update(.init(), at: zero.advanced(by: .seconds(200))).isEmpty)
        #expect(risks.active == [.disk, .heat, .memory])
        var safe = SceneMetrics(available: 45_000_000_000, pressure: .normal, thermal: .nominal)
        #expect(risks.update(safe, at: zero.advanced(by: .seconds(230))).isEmpty && risks.active.isEmpty)
        #expect(risks.update(reading, at: zero.advanced(by: .seconds(231))).isEmpty)
        #expect(risks.active == [.disk, .heat])
        safe.pressure = .unknown
        _ = risks.update(safe, at: zero.advanced(by: .seconds(400)))
        #expect(risks.update(reading, at: zero.advanced(by: .seconds(2200))) == [.disk, .heat])
    }

    @Test func defaultRouteDoesNotStandInForTheDockCable() {
        let wifi = SceneNetwork.Link(device: "en0", kind: .wifi, active: true, address: "192.168.1.2")
        let phone = SceneNetwork.Link(device: "en1", kind: .iphone, active: true, address: "172.20.10.2")
        let vpn = SceneNetwork.Link(device: "utun1", kind: .tunnel, active: true, address: "10.1.1.2")
        let lan = SceneNetwork.Link(device: "en5", kind: .ethernet, active: true, address: "10.0.0.5")
        let down = SceneNetwork.Link(device: "en9", kind: .ethernet, active: false, address: nil)
        let pending = SceneNetwork.Link(device: "en7", kind: .ethernet, active: true, address: nil)
        var net = SceneNetwork.resolve(primary: "en1", links: [wifi, phone, vpn, down])
        #expect(net.wired == false && net.outlet == "iPhone USB" && net.address == phone.address)
        net = .resolve(primary: "en0", links: [wifi, phone, vpn, pending])
        #expect(net.wired == true && net.wiredAddress == nil && net.address == wifi.address)
        net = .resolve(primary: "en0", links: [wifi, pending, lan])
        #expect(net.wired == true && net.wiredAddress == lan.address && net.address == wifi.address)
        net = .resolve(primary: "utun1", links: [wifi, phone, vpn, lan])
        #expect(net.wired == true && net.outlet == "虚拟接口" && net.wiredAddress == lan.address)
        net = .resolve(primary: "utun1", links: [wifi, vpn])
        #expect(net.wired == false && net.outlet == "虚拟接口" && net.address == wifi.address)
    }

    @Test @MainActor func notificationRoutesAreDisjoint() {
        let router = WatchAlertRouter()
        var sceneCount = 0
        var other = [WatchRoute]()
        router.openScenes = { sceneCount += 1 }
        router.open = { other.append($0) }
        router.route(WatchRoute.test.identifier)
        router.route("scenes.future")
        router.route("other.cable")
        for event in SceneNotice.allCases { router.route(event.identifier) }
        #expect(sceneCount == SceneNotice.allCases.count && other == [.test])
    }

    @Test @MainActor func onlyActiveMonitoringReportsRisks() async throws {
        let f = SceneHarness()
        defer { f.cleanup() }
        f.sample.thermal = .critical
        f.sample.available = 18_000_000_000
        let tool = f.make()
        tool.start()
        tool.visible(detail: true, quick: false)
        try await f.wait { tool.monitor.updated != nil }
        #expect(tool.monitor.interval == 5 && f.posts.isEmpty && f.asks == 0)
        tool.setEnabled(true)
        try await f.wait { f.posts.count == 2 }
        #expect(Set(f.posts) == ["scenes.heat", "scenes.disk"])
        #expect(tool.monitor.warnings.count == 2)
        f.callback?(.thermal)
        tool.visible(detail: false, quick: true)
        #expect(tool.monitor.interval == 60)
        await tool.stop()
        #expect(tool.monitor.interval == nil && f.posts.count == 2)
    }

    @Test @MainActor func noCPUValueWithoutTwoValidCountersAndNoStaleReadAfterRestart() {
        let monitor = SceneMonitor(capture: { .init() }, now: { .now })
        let sample = SceneMetrics(ticks: .init(user: 100, system: 100, idle: 0, nice: 0))
        monitor.accept(sample)
        #expect(monitor.cpu == nil)
        monitor.accept(.init(ticks: .init(user: 115, system: 105, idle: 80, nice: 0)))
        #expect(monitor.cpu == 0.2)
        monitor.accept(sample)
        #expect(monitor.cpu == nil)
        monitor.configure(active: true, visible: false)
        monitor.configure(active: false, visible: false)
        #expect(monitor.cpu == nil && monitor.interval == nil)
    }
}
