import Foundation
import SystemConfiguration
import Testing
import ToolboxKit

@testable import CatToolbox

struct NetworkProbeTests {
    let route = NetworkRoute(ipv4: "en0", ipv6: nil, kind: .wifi, proxies: [.http, .https])

    @Test func routeKindRequiresHardwareEvidence() {
        let ethernet = kSCNetworkInterfaceTypeEthernet as String
        #expect(NetworkRoute.Kind.identify(device: "en5", type: ethernet, hardware: nil) == .ethernet)
        #expect(NetworkRoute.Kind.identify(device: "en8", type: ethernet, hardware: "iPhone USB") == .iphone)
        #expect(NetworkRoute.Kind.identify(device: "en8", type: nil, hardware: "USB LAN") == .other)
        #expect(NetworkRoute.Kind.identify(device: "utun4", type: nil, hardware: nil) == .tunnel)
        #expect(
            NetworkRoute.Kind.identify(
                device: "en7", type: kSCNetworkInterfaceTypeIEEE80211 as String, hardware: nil) == .wifi)
    }

    @Test func theThreeSystemPagesAreIndependentOfCampusAuthentication() async {
        let probe = NetworkProbe { target in
            #expect(target != .portal && target != .internet)
            return target == .microsoft ? .timeout : .passed
        }
        let report = await probe.run(route: route) { .outside }
        #expect(report.pages.map(\.id) == [.baidu, .tencent, .microsoft])
        #expect(report.passed == 2)
        #expect(report.conclusion.summary == ToolSummary(.needsAttention, "部分网站未通过"))
        #expect(await CampusSystemPath.checkSystemPage(.portal) == .response)
        #expect(await CampusSystemPath.checkSystemPage(.internet) == .response)
    }

    @Test func twoGatesAndAnotherDefaultRouteStayDistinct() async {
        let probe = NetworkProbe { _ in .passed }
        let phone = NetworkRoute(ipv4: "en6", ipv6: nil, kind: .iphone, proxies: [])
        let direct = await probe.run(route: phone) { .direct(.online) }
        #expect(direct.conclusion.summary.label.contains("iPhone USB"))
        #expect(direct.conclusion.advice.contains("直连通过"))
        for gate in [CampusGate.first, .second] {
            let login = await probe.run(route: phone) { .direct(.login(gate)) }
            #expect(login.conclusion.summary.label == (gate == .first ? "校园网需统一认证" : "校园网需网关认证"))
            #expect(login.conclusion.advice.contains("iPhone USB"))
        }
        let other = NetworkRoute(ipv4: "en6", ipv6: nil, kind: .ethernet, proxies: nil)
        let result = await probe.run(route: other) { .direct(.online) }
        #expect(result.conclusion.summary.label == "校园网不是默认出口")
        #expect(other.proxyLabel == "未知")
        let incomplete = await probe.run(route: route) { .direct(.unknown) }
        #expect(incomplete.conclusion.summary.health == .standby)
    }

    @Test func doNotGuessWhenNetworkEvidenceIsIncomplete() async {
        let probe = NetworkProbe { _ in .passed }
        let absent = NetworkRoute(ipv4: nil, ipv6: nil, kind: nil, proxies: [])
        let ipv6 = NetworkRoute(ipv4: nil, ipv6: "en7", kind: .ethernet, proxies: [])
        let split = NetworkRoute(ipv4: "en0", ipv6: "en7", kind: .wifi, proxies: [])
        for path in [absent, split] {
            let result = await probe.run(route: path) { .noAccess }
            #expect(result.conclusion.summary.health == .standby)
        }
        #expect(ipv6.primary == "en7")
        #expect(!ipv6.split)
        #expect(split.split)
        let offline = await NetworkProbe { _ in .offline }.run(route: absent) { .outside }
        #expect(offline.conclusion.summary.label.contains("未检测到"))
        let ok = await probe.run(route: route) { .noAccess }
        #expect(ok.conclusion.summary.health == .active)
        #expect(ok.campus != .direct(.online))
    }

    @Test func keepPermissionAndBrowserBoundaries() async {
        let link = CampusLink(name: "en0", ssid: CampusLink.names[0], address: "10.0.0.2")
        for (access, expected) in [
            (NetworkSnapshot.CampusAccess.unapproved, CampusCheck.noAccess), (.busy, .busy), (.manual, .manual),
            (.available, .unavailable),
        ] {
            let value = NetworkSnapshot(route: route, access: access, link: link, interface: nil)
            #expect(await value.campusCheck() == expected)
        }
        let outside = NetworkSnapshot(route: route, access: .available, link: nil, interface: nil)
        #expect(await outside.campusCheck() == .outside)
    }

    @Test func httpRefusalDoesNotImplyConnectivityLoss() async {
        let result = await NetworkProbe { site in
            site == .microsoft ? .http(403) : .passed
        }.run(route: route) { .direct(.online) }
        #expect(result.pages.last?.check.label == "HTTP 403")
        #expect(result.passed == 2)
        #expect(result.conclusion.summary.label == "部分站点响应异常")
        #expect(result.conclusion.advice.contains("HTTP"))
    }

    @Test func failuresSuggestChecksWithoutDeclaringCause() async {
        #expect(PageCheck.failure(URLError(.cannotFindHost)) == .dns)
        #expect(PageCheck.failure(URLError(.timedOut)) == .timeout)
        #expect(PageCheck.failure(URLError(.secureConnectionFailed)) == .tls)
        #expect(PageCheck.failure(URLError(.notConnectedToInternet)) == .offline)
        for reason in [PageCheck.dns, .timeout, .tls, .response] {
            let r = await NetworkProbe { _ in reason }.run(route: route) { .direct(.online) }
            #expect(r.conclusion.summary.health == .needsAttention)
            #expect(r.passed == 0)
            #expect(!r.conclusion.summary.label.contains("需登录"))
        }
    }
}
