import Foundation
import Observation
import SwiftUI
import Testing

@testable import ToolboxKit

private let sample = ToolDescriptor(id: "sample", name: "测试", symbol: "timer")
@MainActor @Observable private final class FixtureModule: ToolboxModule {
    let descriptor: ToolDescriptor
    let context: ToolContext
    var summary: ToolSummary { ToolSummary(.active, "工作中") }
    var isEnabled = true
    var calls: [String] = []
    init(_ ctx: ToolContext) {
        context = ctx
        descriptor = ctx.descriptor
    }
    func setEnabled(_ value: Bool) { isEnabled = value }
    func start() { calls.append("start") }
    func refresh(_ reason: RefreshReason) { calls.append("refresh") }
    func stop() async { calls.append("stop") }
    func quickView() -> AnyView { AnyView(EmptyView()) }
    func detailView() -> AnyView { AnyView(EmptyView()) }
}
@Test @MainActor func moduleRuntimeDoesNotTiePinningToBackgroundLifecycle() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let journal = ActivityJournal(directory: directory)
    let extra = ToolDescriptor(id: "extra", name: "独立", symbol: "clock")
    var routed = ""
    let builds = [sample, extra].map { ToolRegistration($0, build: FixtureModule.init) }
    let root = ToolRegistry(registrations: builds, root: directory, journal: journal) { routed = $0 }
    let first = try #require(root.module("sample") as? FixtureModule)
    let next = try #require(root.module("extra") as? FixtureModule)
    root.refresh(.wake)
    root.start()
    root.start()
    root.setPinned("sample", false)
    root.move("sample", by: 1)
    root.refresh(.systemChange)
    #expect(root.quickModules.count == 1)
    #expect(first.isEnabled && first.calls == ["start", "refresh"])
    #expect(first.context.storage.file != next.context.storage.file)
    try first.context.storage.write(123)
    #expect(next.context.storage.read(Int.self) == nil)
    first.context.openDetails()
    #expect(routed == "sample")
    first.context.record("开关已更新")
    #expect(journal.items.first?.source == "sample")
    await root.stop()
    await root.stop()
    #expect(first.calls == ["start", "refresh", "stop"])
    #expect(first.calls == next.calls)
    let reloaded = ToolRegistry(registrations: builds, root: directory, journal: journal) { _ in }
    #expect(reloaded.layout.order == ["extra", "sample"])
    #expect(reloaded.layout.visible == ["extra"])
}
@Test @MainActor func skippingPresentationDoesNotDisableOtherRefreshes() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let auth = ToolDescriptor(id: "campus", name: "认证", symbol: "wifi")
    let registry = ToolRegistry(
        registrations: [auth, sample].map { ToolRegistration($0, build: FixtureModule.init) },
        root: dir, journal: ActivityJournal(directory: dir)
    ) { _ in }
    let first = try #require(registry.module("campus") as? FixtureModule)
    let second = try #require(registry.module("sample") as? FixtureModule)
    registry.start()
    registry.refresh(.presentation, excluding: "campus")
    #expect(first.calls == ["start"])
    #expect(second.calls == ["start", "refresh"])
    registry.refresh(.wake)
    registry.refresh(.presentation)
    await registry.stop()
    #expect(first.calls == ["start", "refresh", "refresh", "stop"])
    #expect(second.calls.count == first.calls.count + 1)
}

@Test @MainActor func cancelledPulseStaysStopped() async throws {
    let timer = ToolPulse()
    var ticks = 0
    timer.start(every: .seconds(10)) { ticks += 1 }
    try await Task.sleep(for: .milliseconds(80))
    timer.stop()
    #expect(ticks == 1 && !timer.running)
    timer.start(every: .milliseconds(100), immediately: false) { ticks += 1 }
    timer.stop()
    try await Task.sleep(for: .milliseconds(150))
    #expect(ticks == 1)
}

@Test @MainActor func onlyInterestedToolsReceiveApplicationEvents() async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let watching = ToolDescriptor(
        id: "watching", name: "观察", symbol: "eye",
        observedApplications: ["local.example.test"])
    let registry = ToolRegistry(
        registrations: [sample, watching].map { ToolRegistration($0, build: FixtureModule.init) },
        root: dir, journal: ActivityJournal(directory: dir)
    ) { _ in }
    registry.applicationChanged("local.example.test")
    registry.start()
    registry.setPinned("watching", false)
    registry.applicationChanged("local.example.other")
    registry.applicationChanged("local.example.test")
    await registry.stop()
    registry.applicationChanged("local.example.test")
    #expect((registry.module("sample") as? FixtureModule)?.calls == ["start", "stop"])
    #expect((registry.module("watching") as? FixtureModule)?.calls == ["start", "refresh", "stop"])
}
