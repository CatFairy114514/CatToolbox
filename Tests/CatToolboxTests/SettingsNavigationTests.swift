import Foundation
import Testing

@testable import CatToolbox

@Test @MainActor func historyRestoresFilteredActivityAndClearsForwardOnBranch() {
    let path = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let host = CatToolbox.Host(directory: path, mock: "ready")
    host.destination = .tool("scenes")
    host.openActivity(source: "scenes")
    host.destination = .settings
    host.goBack()
    #expect(host.destination == .activity && host.activitySource == "scenes")
    host.goBack()
    #expect(host.destination == .tool("scenes") && host.activitySource.isEmpty)
    host.goForward()
    #expect(host.activitySource == "scenes")
    host.destination = .tool("network")
    host.goForward()
    #expect(host.destination == .tool("network") && host.future.isEmpty)
    for i in 0..<110 { host.destination = i % 2 == 0 ? .dashboard : .activity }
    #expect(host.past.count == 40)
}

@Test @MainActor func settingsLookupIsLocalAndDoesNotActivateServices() throws {
    let path = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let host = CatToolbox.Host(directory: path, mock: "ready")
    let ids = host.registry.orderedModules.map { $0.descriptor.id }
    let enabled = host.registry.orderedModules.map { $0.isEnabled }
    let saved = host.registry.layout
    let topics: [(String, Destination, String)] = [
        ("UU 主屏", .tool("awake"), "awake.auto"), ("MC", .tool("scenes"), "top"),
        ("UU 镜像", .tool("awake"), "awake.displayProfile"), ("认证窗口", .tool("campus"), "campus.behavior"),
        ("剪切板", .tool("clipboard"), "top"), ("阈值", .tool("resources"), "watch.rules"),
        ("密码", .tool("campus"), "top"), ("USB", .tool("network"), "net.order"),
        ("CPU", .dashboard, "metric.CPU"), ("GPU", .dashboard, "metric.GPU"),
        ("进程", .dashboard, "board.processes"), ("热状态", .dashboard, "board.status"),
        ("排列", .settings, "settings.order"), ("日志", .activity, "top"),
    ]
    for (text, page, area) in topics {
        host.searchText = text
        let match = try #require(host.matches.first)
        host.follow(match)
        #expect(host.destination == page)
        #expect(host.settingsFocus?.section == area)
        if text == "GPU" { #expect(host.dashboard.metric == .gpu && host.inspecting) }
        if text == "进程" { #expect(!host.inspecting) }
        #expect(host.searchText.isEmpty)
    }
    host.searchText = "热状态"
    host.follow(try #require(host.matches.first))
    #expect(host.settingsFocus?.section == "board.status")
    host.inspect(.cpu)
    #expect(host.settingsFocus == nil)
    host.goBack()
    #expect(host.destination == .dashboard && !host.inspecting && host.settingsFocus == nil)
    host.searchText = "no results are expected"
    #expect(host.matches.isEmpty)
    #expect(host.registry.layout == saved)
    #expect(host.registry.orderedModules.map { $0.descriptor.id } == ids)
    #expect(host.registry.orderedModules.map { $0.isEnabled } == enabled)
    #expect((host.registry.module("network") as? NetworkTool)?.running == false)
    #expect(!host.dashboard.sampling)
}
