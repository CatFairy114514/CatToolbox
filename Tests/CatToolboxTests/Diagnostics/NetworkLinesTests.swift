import Foundation
import Testing

@testable import CatToolbox

struct LinesFixture {
    let order = ["wired", "bridge", "wifi", "phone", "vpn", "disabled", "spare"]
    var services: [NetworkLine] {
        [
            .init(id: "wired", kind: .ethernet, device: "en7", name: "LAN", enabled: true, connected: false),
            .init(id: "bridge", kind: .other, device: "bridge0", name: "", enabled: true, connected: true),
            .init(id: "wifi", kind: .wifi, device: "en0", name: "校园", enabled: true, connected: true),
            .init(id: "phone", kind: .iphone, device: "en4", name: "任意名称", enabled: true, connected: false),
            .init(id: "vpn", kind: .tunnel, device: "utun2", name: "", enabled: true, connected: true),
            .init(id: "disabled", kind: .wifi, device: "en8", name: "Wi-Fi 2", enabled: false, connected: false),
            .init(id: "spare", kind: .ethernet, device: "en9", name: "LAN", enabled: true, connected: false),
            .init(id: "extra", kind: .ethernet, device: "en2", name: "LAN", enabled: true, connected: false),
        ]
    }
    func read(_ ids: [String]? = nil, location: String = "main") throws -> NetworkLines {
        try NetworkLines(location: location, order: ids ?? order, services: services)
    }
}

@Test func networkLinesOnlyMoveConfiguredPhysicalSlots() throws {
    let fixture = LinesFixture()
    let lines = try fixture.read()
    #expect(lines.choices.map(\.id) == ["wired", "wifi", "phone", "disabled", "spare"])
    #expect(lines.preferred?.id == "wired")
    #expect(lines.choices.first(where: \.connected)?.id == "wifi")
    #expect(Set(lines.choices.map(lines.title)).count == 5)
    for id in ["bridge", "vpn", "disabled", "extra", "gone"] {
        #expect(throws: LineIssue.unsupported) { try lines.preferring(id) }
    }
    for line in lines.choices where line.enabled {
        let next = try lines.preferring(line.id)
        #expect(next[0] == line.id)
        #expect(lines.allows(next))
        #expect(next[1] == "bridge" && next[4] == "vpn" && next[5] == "disabled")
    }
    #expect(try lines.preferring("phone") == ["phone", "bridge", "wired", "wifi", "vpn", "disabled", "spare"])
    #expect(try lines.preferring("wired") == fixture.order)
    var tampered = fixture.order
    tampered.swapAt(0, 1)
    #expect(!lines.allows(tampered))
    #expect(!lines.allows(fixture.order + ["wifi"]))
    #expect(!lines.allows(["wired"]))
    #expect(throws: LineIssue.unavailable) { try fixture.read(["wifi", "wifi"]) }
    #expect(throws: LineIssue.unavailable) { try fixture.read([]) }
}

@Test func networkLinesRejectStaleConfigurationsButNotLinkRenewal() throws {
    let fixture = LinesFixture()
    let lines = try fixture.read()
    let order = try lines.preferring("wifi")
    #expect(try !lines.sameConfiguration(as: fixture.read(order)))
    #expect(try !lines.sameConfiguration(as: fixture.read(location: "away")))
    var services = fixture.services
    func updated() throws -> NetworkLines {
        try NetworkLines(location: "main", order: fixture.order, services: services)
    }
    services[0] = .init(id: "wired", kind: .ethernet, device: "en7", name: "LAN", enabled: true, connected: true)
    #expect(try lines.sameConfiguration(as: updated()))
    services[0] = .init(id: "wired", kind: .ethernet, device: "en7", name: "LAN", enabled: false, connected: true)
    #expect(try !lines.sameConfiguration(as: updated()))
    services[0] = .init(id: "wired", kind: .ethernet, device: "en9", name: "LAN", enabled: true, connected: true)
    #expect(try !lines.sameConfiguration(as: updated()))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_LINES"] == "1"))
func networkLinesLocalReadOnly() throws {
    let lines = try LineInventory.read()
    let route = NetworkRoute.current()
    #expect(!lines.choices.isEmpty)
    for line in lines.choices where line.enabled {
        let order = try lines.preferring(line.id)
        #expect(lines.allows(order))
    }
    #expect(try LineInventory.read().sameConfiguration(as: lines))
    print("Default route", route.label, "available services", lines.choices.map(\.title))
}

@Test func adaptersKeepStableButtonsWhenPromotedAndShowMissingServices() throws {
    let fixture = LinesFixture()
    let lines = try fixture.read()
    let promoted = try fixture.read(lines.preferring("spare"))
    #expect(promoted.preferred?.id == "spare")
    #expect(promoted.options(for: .ethernet) == lines.options(for: .ethernet))
    #expect(promoted.options(for: .ethernet).map(promoted.compactTitle) == ["网口 en7", "网口 en9"])
    let missing = try fixture.read(fixture.order.filter { $0 != "phone" })
    let placeholder = try #require(missing.options(for: .iphone).first)
    #expect(placeholder.id.isEmpty && !placeholder.enabled && placeholder.title == "iPhone USB")
    #expect(throws: LineIssue.unsupported) { try missing.preferring(placeholder.id) }
}
