import Foundation
import Network
import Testing
import ToolboxKit

@testable import CatToolbox

struct CampusCoreTests {
    private let link = CampusLink(name: "en0", ssid: "SDTEC-CMCC", address: "10.1.2.3")!
    private let success = Data(
        "HTTP/1.0 200 OK\r\n\r\n<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>\n".utf8)
    private let first = Data(
        "HTTP/1.1 200 OK\r\n\r\n<script>top.self.location.href='http://10.30.45.4/eportal/index.jsp?dynamic=1'</script>"
            .utf8)
    private let second = "<title>上网登录页</title>Dr.COM var authuserfield='DDDDD'; var authpassfield=\"upass\";"

    @Test func manualLoginChecksTwoIndependentHostsWithoutPortal() async {
        let apple = success
        let robots = Data("HTTP/1.0 200 OK\r\n\r\nUser-agent: *\nDisallow: /private".utf8)
        let missing = await CampusTransport.gather(
            includePortal: false, current: { true },
            read: { endpoint in
                #expect(endpoint != .portal)
                return endpoint == .internet ? apple : Data()
            })
        #expect(missing.reachability == .unknown)
        let passed = await CampusTransport.gather(
            includePortal: false, current: { true },
            read: { endpoint in
                #expect(endpoint != .portal)
                return endpoint == .internet ? apple : robots
            })
        #expect(passed.reachability == .online)
        let changed = await CampusTransport.gather(
            includePortal: false, current: { false },
            read: { _ in
                Issue.record("Read after network changed")
                return robots
            })
        #expect(changed.reachability == .unknown)
    }

    @Test func isolatedAppleResponseCannotSkipTheSecondGate() async {
        let page = Data(("HTTP/1.0 200 OK\r\n\r\n" + second).utf8)
        let apple = success
        let actual = await CampusTransport.gather(
            includePortal: true, current: { true },
            read: { site in
                switch site {
                case .portal: return page
                case .internet: return apple
                default: throw CampusIssue.unavailable
                }
            })
        #expect(actual.reachability == .login(.second))
        #expect(!CampusHTTP.verified(.baidu, response: apple))
        #expect(!CampusHTTP.verified(.tencent, response: page))
        #expect(!CampusHTTP.isOrdinaryPage("<html>User-agent: a\nDisallow:</html>"))
        #expect(!CampusHTTP.isOrdinaryPage("User-agent: *\n"))
        #expect(CampusHTTP.isOrdinaryPage("#Example\nUser-Agent: *\r\nDisallow: /"))
        #expect(CampusHTTP.isOrdinaryPage(#"User-agent: *\nDisallow: \nSitemap: https://site.test/"#))
    }

    @Test func systemPathCannotAuthenticateOrClaimThePhoneConnection() async {
        let phone = CampusSystemPath(primary: "en5", usesProxy: true)
        let proxy = CampusSystemPath(primary: link.name, usesProxy: true)
        let ordinary = CampusSystemPath(primary: link.name, usesProxy: false)
        #expect(
            await CampusSystemPath.verify(
                link, route: { phone },
                read: { _ in
                    Issue.record("Checked an unrelated primary network")
                    return true
                }) == .otherRoute)
        #expect(
            await CampusSystemPath.verify(link, route: { proxy }, read: { _ in false })
                == .problem(.routeUnavailable))
        #expect(
            await CampusSystemPath.verify(link, route: { proxy }, read: { $0 != .microsoft })
                == .problem(.partialAccess)
        )
        #expect(await CampusSystemPath.verify(link, route: { proxy }, read: { $0 != .baidu }) == .online)
        #expect(await CampusSystemPath.verify(link, route: { ordinary }, read: { $0 == .baidu }) == .online)
        #expect(
            CampusSystemPath(primary: nil, usesProxy: false).result(
                wifi: link.name, localPage: true, externalPage: true) == .problem(.routeUnavailable))
    }

    @Test func exactWiFiNamesAndPhysicalAddressesOnly() {
        let expected = [
            "SDTEC-CMCC", "SDTEC-GUEST", "CMCC-13513", "CMCC-13513-5G",
            "CMCC-13506", "CMCC-13506-5G", "CMCC-13511", "CMCC-13511-5G",
        ]
        #expect(Set(CampusLink.names) == Set(expected))
        #expect(CampusLink.names.count == expected.count)
        for name in CampusLink.names {
            #expect(CampusLink(name: "en1", ssid: name, address: "10.0.1.3") != nil)
        }
        for name in [
            nil, "", "SDTEC", "SDTEC-CMCC ", "SDTEC-GUEST-test", "<redacted>", "sdtec-guest",
            "CMCC-13512", "CMCC-13512-5G", "CMCC-13511-5g", "CMCC-13506_5G", "CMCC-13513 ",
            "CMCC-135110", "cmcc-13511", "CMCC-13513-test", "CMCC-13313",
        ] {
            #expect(CampusLink(name: "en0", ssid: name, address: link.address) == nil)
        }
        for name in ["utun2", "awdl0", "lo0", "en0\n"] {
            #expect(CampusLink(name: name, ssid: link.ssid, address: link.address) == nil)
        }
        for ip in ["", "0.0.0.0", "169.254.1.2", "127.0.0.1", "224.0.0.1"] {
            #expect(CampusLink(name: "en0", ssid: link.ssid, address: ip) == nil)
        }
    }

    @Test func cmccConsentAndPortalAreNetworkScoped() throws {
        var old = CampusSettings()
        old.hasAccount = true
        old.allowHTTP = true
        let data = try JSONEncoder().encode(old)
        var prefs = try JSONDecoder().decode(CampusSettings.self, from: data)
        #expect(prefs.needsCMCCConsent)
        for ssid in CampusLink.names {
            #expect(prefs.allowsHTTP(for: ssid) == ssid.hasPrefix("SDTEC-"))
            let current = try #require(CampusLink(name: "en0", ssid: ssid, address: link.address))
            for name in CampusLink.names {
                let url = try #require(URL(string: "http://10.30.45.4/portal/entry?ssid=\(name)"))
                #expect(CampusPolicy.accepts(url, gate: .first, link: current) == (name == ssid))
            }
        }
        prefs.cmccHTTPConsent = true
        #expect(!prefs.needsCMCCConsent)
        for name in CampusLink.names { #expect(prefs.allowsHTTP(for: name)) }
        #expect(!prefs.allowsHTTP(for: "CMCC-13512"))
        prefs.allowHTTP = false
        for name in CampusLink.names { #expect(!prefs.allowsHTTP(for: name)) }
    }

    @Test func gateEvidenceAndStrongInternetCheck() {
        #expect(CampusHTTP.stage(first) == .first)
        #expect(CampusTransport.inspect(portal: first, verified: [.internet]).reachability == .login(.first))
        #expect(CampusTransport.inspect(portal: first, verified: []).reachability == .login(.first))
        #expect(CampusTransport.inspect(portal: nil, verified: []).reachability == .unknown)
        #expect(CampusTransport.inspect(portal: nil, verified: [.baidu]).reachability == .unknown)
        for content in [
            "Success", "<title>注销页</title>Dr.COM DDDDD upass", "http://10.30.45.4/eportal/index.jsp",
            "<script>location.href='http://10.30.45.4.evil.invalid/eportal/index.jsp'</script>",
            "<title>上网登录页</title>Dr.COM", "authsuccess=1",
        ] {
            let data = Data(("HTTP/1.0 200 OK\r\n\r\n" + content).utf8)
            #expect(CampusTransport.inspect(portal: data, verified: [.internet]).reachability == .unknown)
        }
        let redirect = Data(
            "HTTP/1.1 302 Found\r\nLocation: http://10.30.45.4/eportal/index.jsp?token=x\r\n\r\n".utf8)
        #expect(CampusHTTP.stage(redirect) == .first)
        #expect(
            CampusHTTP.stage(
                Data(
                    "HTTP/1.1 302 Found\r\nLocation: https://example.invalid\r\nLocation: http://10.30.45.4/eportal/index.jsp\r\n\r\n"
                        .utf8)) == nil)
    }

    @Test func probeKeepsOnlyOneFreshSchoolRedirectAndOnlineWins() throws {
        let target = "http://10.30.45.4/eportal/index.jsp?ssid=SDTEC-CMCC&wlanuserip=10.1.2.3&value=a%2Bb%26c"
        let script = "<script>top.self.location.href='\(target)'</script>"
        for reply in [
            "HTTP/1.1 302 Found\r\nLocation: \(target)\r\n\r\n",
            "HTTP/1.0 200 OK\r\n\r\n" + script,
            "HTTP/1.0 200 OK\r\n\r\n<script>window.location.replace(\"\(target)\")</script>",
        ] {
            let bytes = Data(reply.utf8)
            guard case .first(let url) = CampusTransport.inspect(portal: bytes, verified: []) else {
                Issue.record("Missing current portal entry")
                continue
            }
            #expect(url.absoluteString == target)
            #expect(
                CampusTransport.inspect(portal: bytes, verified: [.internet, .baidu]).reachability == .online)
        }
        for bad in [
            script + script, "<a href='\(target)'>login</a>",
            script.replacingOccurrences(of: "10.30.45.4/", with: "10.30.45.4.example.invalid/"),
            script.replacingOccurrences(of: "10.30.45.4/", with: "10.30.45.4@other.invalid/"),
            script.replacingOccurrences(of: "index.jsp?", with: "logout?"),
        ] {
            #expect(CampusHTTP.stage(Data(("HTTP/1.0 200 OK\r\n\r\n" + bad).utf8)) == nil)
        }
    }

    @Test func opaqueControllerParametersNeedVerifiedLandingBeforeSSO() throws {
        let target = try #require(URL(string: "http://10.30.45.4/eportal/index.jsp?ssid=opaque&wlanuserip=token"))
        let landing = try #require(
            URL(string: "http://10.30.45.4/portal/portal-main?userIp=10.1.2.3&ssid=SDTEC-CMCC"))
        let sso = try #require(
            URL(string: "https://sso.tec.suda.edu.cn/login?service=http%3A%2F%2F10.30.45.4%2Fcas-sso%2Flogin"))
        var policy = CampusNavigation(gate: .first, link: link, firstEntry: target)
        #expect(policy.startURL == target && policy.needsConfirmation)
        #expect(policy.refusal(target) == nil)
        #expect(policy.refusal(target, method: "POST") != nil)
        #expect(policy.refusal(sso) == .unverified)
        #expect(policy.refusal(landing, method: "POST") == .unverified)
        #expect(policy.refusal(try #require(URL(string: target.absoluteString + "&replaced=yes"))) == .ssid)
        for suffix in ["&userIp=10.1.2.4", "&ssid=SDTEC-GUEST", "&ssid=SDTEC-CMCC", "&action=logout"] {
            let other = try #require(URL(string: landing.absoluteString + suffix))
            #expect(policy.refusal(other) != nil)
            policy.committed(other)
            #expect(policy.needsConfirmation)
        }
        #expect(policy.refusal(landing) == nil)
        policy.committed(landing)
        #expect(policy.refusal(sso) == nil)
        #expect(policy.refusal(target) != nil)
        let second = CampusNavigation(gate: .second, link: link, firstEntry: target)
        #expect(second.startURL == CampusPolicy.entry)
        #expect(second.refusal(target) != nil)
    }

    @Test func guestEntryAndIdentityPickerStayBoundToTheVerifiedGuestLink() throws {
        let guest = try #require(CampusLink(name: "en0", ssid: "SDTEC-GUEST", address: "10.1.2.3"))
        let endpoint = "http://10.30.45.4/eportal/guest.jsp?wlanuserip=opaque&ssid=opaque"
        let response = Data("HTTP/1.0 200 OK\r\n\r\n<script>top.self.location.href='\(endpoint)'</script>".utf8)
        guard case .first(let entry) = CampusHTTP.inspectPortal(response) else {
            Issue.record("Guest portal not recognized")
            return
        }
        #expect(CampusNavigation(gate: .first, link: link, firstEntry: entry).refusal(entry) == .entry)
        var nav = CampusNavigation(gate: .first, link: guest, firstEntry: entry)
        #expect(nav.refusal(entry) == nil)
        #expect(nav.needsConfirmation)
        let base = "http://10.30.45.4"
        let query = "?userIp=10.1.2.3&ssid=SDTEC-GUEST"
        let parent = try #require(URL(string: base + "/portal/entry/pc/guestAuthenticate;from="))
        let frame = try #require(URL(string: base + "/cas-sso/login" + query))
        #expect(!nav.allowsIdentityFrame(parent: parent, child: frame, method: "GET"))
        nav.committed(try #require(URL(string: base + "/portal/portal-main" + query)))
        #expect(!nav.needsConfirmation)
        #expect(nav.refusal(entry) != nil)
        #expect(nav.allowsIdentityFrame(parent: parent, child: frame, method: "GET"))
        #expect(!nav.allowsIdentityFrame(parent: parent, child: frame, method: "POST"))
        #expect(!nav.allowsIdentityFrame(parent: frame, child: frame, method: "GET"))
        for bad in [
            "https://sso.tec.suda.edu.cn/login" + query, base + "/cas-sso/login", base + "/cas-sso/jump" + query,
            frame.absoluteString + "&ssid=SDTEC-GUEST", frame.absoluteString + "&action=logout",
            frame.absoluteString.replacingOccurrences(of: "10.1.2.3", with: "10.1.2.4"),
        ] {
            #expect(
                !nav.allowsIdentityFrame(parent: parent, child: try #require(URL(string: bad)), method: "GET"))
        }
    }

    @Test func onlySwitchGuestIdentityOnceBeforeFirstLogin() throws {
        var steps = CampusSteps(gate: .first, allowHTTP: false)
        #expect(try steps.next(.guest) == .chooseUser)
        #expect(try steps.next(.guest) == nil)
        #expect(!steps.submitted && !steps.mayProbe)
        #expect(try steps.next(.sso) == .loginSSO)
        #expect(throws: CampusIssue.unexpected) { try steps.next(.guest) }
        var second = CampusSteps(gate: .second, allowHTTP: true)
        #expect(throws: CampusIssue.unexpected) { try second.next(.guest) }
        #expect(throws: CampusIssue.invalidAccount) { try second.next(.invalidAccount) }
        #expect(throws: CampusIssue.gatewayUnavailable) { try second.next(.gatewayUnavailable) }
    }

    @Test func drcomGBKWithPersistentConnection() throws {
        let gb = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let body = try #require(second.data(using: gb))
        var data = Data("HTTP/1.1 200 OK\r\nConnection: keep-alive\r\nContent-Length: \(body.count)\r\n\r\n".utf8)
        data.append(body)
        #expect(CampusHTTP.receivedWholeBody(data))
        #expect(CampusHTTP.stage(data) == .second)
        #expect(CampusHTTP.stage(data.dropLast()) == nil)
        #expect(!CampusHTTP.receivedWholeBody(data.dropLast()))
        #expect(CampusHTTP.stage(data + Data([0])) == nil)
        #expect(CampusHTTP.stage(Data(repeating: 0, count: CampusHTTP.limit + 1)) == nil)
    }

    @Test func allowedDestinationsDoNotMakeAnOpenProxy() {
        for (name, port) in [
            ("10.30.45.4", 80), ("10.9.1.3", 80), ("10.9.1.3", 801), ("sso.tec.suda.edu.cn", 443),
        ] {
            #expect(CampusRelay.Destination(name, UInt16(port)) != nil)
        }
        for (name, port) in [
            ("10.30.45.4", 801), ("10.9.1.3", 22), ("10.9.1.3", 443),
            ("sso.tec.suda.edu.cn", 80), ("sso.tec.suda.edu.cn.invalid", 443),
            ("localhost", 80), ("127.0.0.1", 80), ("[::1]", 80), ("10.9.1.03", 80),
        ] {
            #expect(CampusRelay.Destination(name, UInt16(port)) == nil)
        }
    }

    @Test func navigationPolicyIsScopedToGateAndLink() throws {
        func accepts(_ text: String, _ gate: CampusGate = .first, _ method: String = "GET") -> Bool {
            guard let uri = URL(string: text) else { return false }
            return CampusPolicy.accepts(uri, method: method, gate: gate, link: link)
        }
        #expect(accepts("http://10.9.1.3/"))
        #expect(accepts("http://10.30.45.4/eportal/index.jsp?wlanuserip=10.1.2.3&ssid=SDTEC-CMCC"))
        #expect(
            accepts(
                "https://sso.tec.suda.edu.cn/login?service=http%3A%2F%2F10.30.45.4%2Fcas-sso%2Fcallback", .first,
                "POST"))
        #expect(accepts("http://10.30.45.4/portal/entry/pc/serviceSelection;flowParams=undefined;from="))
        #expect(accepts("http://10.9.1.3:801/eportal/", .second))
        for text in [
            "https://sso.tec.suda.edu.cn/login?service=https%3A%2F%2Fexample.invalid",
            "http://sso.tec.suda.edu.cn:443/login", "https://sso.tec.suda.edu.cn/logout",
            "https://sso.tec.suda.edu.cn.evil.invalid/login", "http://10.30.45.4/portal/../logout",
            "http://10.30.45.4/portal/entry?userIp=10.2.2.3", "http://10.30.45.4/portal/entry?ssid=SDTEC-GUEST",
            "http://other@10.30.45.4/portal/", "http://10.30.45.4:65536/portal/", "file:///tmp/login",
            "data:text/html,login",
        ] { #expect(!accepts(text)) }
        #expect(!accepts("http://10.9.1.3/", .first, "POST"))
        #expect(!accepts("http://10.9.1.3/", .second, "DELETE"))
        #expect(!accepts("http://10.9.1.3/F.htm", .second))
        #expect(!accepts("http://10.9.1.3:801/eportal/?a=logout", .second))
        #expect(!accepts("https://sso.tec.suda.edu.cn/login", .second))
    }

    @Test func scopedDNSChecksQuestionCompressionAndAnswerOwner() {
        let query = CampusDNS(host: "sso.tec.suda.edu.cn", id: 42)
        var good = query.packet
        good[2] = 0x81
        good[3] = 0x80
        good[7] = 1
        good.append(Data([192, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 10, 1, 2, 3]))
        #expect(query.answers(good) == [IPv4Address("10.1.2.3")!])
        for i in 0..<good.count { #expect(query.answers(good.prefix(i)).isEmpty) }
        for i in [0, 1, 3, 5, 14] {
            var bad = good
            bad[i] ^= 1
            #expect(query.answers(bad).isEmpty)
        }
        for ip in ["127.0.0.1", "0.0.0.0", "198.18.1.1", "198.19.254.2", "224.0.0.1", "169.254.2.1"] {
            let bad = good.dropLast(4) + IPv4Address(ip)!.rawValue
            #expect(query.answers(bad).isEmpty)
        }
        var other = good
        other[query.packet.count + 1] = 16
        #expect(query.answers(other).isEmpty)
        var cycle = good
        cycle[query.packet.count + 1] = UInt8(query.packet.count)
        #expect(query.answers(cycle).isEmpty)
        var alias = query.packet
        alias[2] = 0x81
        alias[7] = 2
        alias.append(Data([192, 12, 0, 5, 0, 1, 0, 0, 0, 60, 0, 6, 3, 97, 98, 99, 192, 16]))
        alias.append(Data([192, UInt8(query.packet.count + 12), 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 10, 8, 1, 1]))
        #expect(query.answers(alias) == [IPv4Address("10.8.1.1")!])
    }

    @Test func bothGatesAndSingleClickReservation() throws {
        var first = CampusSteps(gate: .first, allowHTTP: false)
        #expect(try first.next(.sso) == .loginSSO)
        #expect(try first.next(.sso) == nil)
        #expect(try first.next(.gateway) == .chooseGateway)
        #expect(try first.next(.gateway) == nil)
        #expect(try first.next(.gatewayReady) == .confirmGateway)
        #expect(try first.next(.gatewayReady) == nil)
        var second = CampusSteps(gate: .second, allowHTTP: true)
        #expect(throws: CampusIssue.ambiguous) { try second.next(.gateway) }
        #expect(try second.next(.drcom) == .loginDrcom)
        #expect(try second.next(.drcom) == nil)
        #expect(try second.next(.waiting) == nil)
        #expect(try second.next(.online) == nil)
        #expect(second.mayProbe && !second.selectionSeen && !second.confirmed)
        #expect(throws: CampusIssue.unexpected) { try second.next(.sso) }
        #expect(throws: CampusIssue.rejected) { try second.next(.rejected) }
        #expect(throws: CampusIssue.challenge) { try second.next(.challenge) }
        var blocked = CampusSteps(gate: .second, allowHTTP: false)
        #expect(throws: CampusIssue.needsHTTP) { try blocked.next(.drcom) }
    }

    @Test func onlyAcceptsExactDeviceLogoutPrompt() {
        #expect(CampusDeviceList.acceptsPrompt("确定下线此终端"))
        #expect(CampusDeviceList.acceptsPrompt("确定下线此终端？"))
        for text in ["确定注销并解绑Mac", "确定注销?", "确定下线所有终端", "解除绑定", "确定下线此终端并解绑", "继续"] {
            #expect(!CampusDeviceList.acceptsPrompt(text))
        }
        var first = CampusSteps(gate: .first, allowHTTP: true)
        var second = CampusSteps(gate: .second, allowHTTP: false)
        #expect(throws: CampusIssue.deviceLimit) { try first.next(.deviceLimit) }
        #expect(throws: CampusIssue.deviceLimit) { try second.next(.deviceLimit) }
    }

    @Test @MainActor func capacityPreferenceMigratesAndDoesNotResetPendingAttempt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let context = ToolContext(
            descriptor: CampusTool.info, root: dir, journal: ActivityJournal(directory: dir), present: { _ in })
        var legacy = CampusSettings()
        legacy.hasAccount = true
        legacy.enabled = true
        legacy.allowHTTP = true
        legacy.cmccHTTPConsent = true
        try legacy.attempts.reserve(.second)
        try context.storage.write(legacy)
        let tool = CampusTool(context: context)
        #expect(tool.settings.clearsFullList)
        tool.setClearOnLimit(false)
        let restored = CampusTool(context: context)
        #expect(!restored.settings.clearsFullList)
        #expect(restored.settings.allowsHTTP(for: "CMCC-13511"))
        #expect(restored.settings.attempts.reserved == .second)
        restored.setClearOnLimit(true)
        let enabled = CampusTool(context: context)
        #expect(enabled.settings.clearsFullList)
        #expect(enabled.settings.attempts.reserved == .second)
    }

    @Test func persistedCooldownFailsClosedThroughRestarts() throws {
        var prefs = CampusSettings()
        #expect(!prefs.allowHTTP && !prefs.hasAccount && !prefs.enabled)
        try prefs.attempts.reserve(.first)
        let bytes = try JSONEncoder().encode(prefs)
        var restored = try JSONDecoder().decode(CampusSettings.self, from: bytes)
        #expect(throws: CampusIssue.limited) { try restored.attempts.reserve(.first) }
        restored.attempts.observe(.unknown)
        #expect(restored.attempts.reserved == .first)
        restored.attempts.observe(.login(.second))
        try restored.attempts.reserve(.second)
        restored.attempts.observe(.login(.first))
        #expect(throws: CampusIssue.limited) { try restored.attempts.reserve(.first) }
        restored.attempts.observe(.online)
        #expect(restored.attempts.reserved == nil)
        try restored.attempts.reserve(.first)
        restored.attempts.retry()
        #expect(restored.attempts.reserved == nil)
    }

    @Test @MainActor func sequenceCanSkipEitherOrBothGates() async throws {
        for initial in [CampusReachability.online, .login(.first), .login(.second)] {
            var visits: [CampusGate] = []
            var reports: [CampusProgress] = []
            let flow = CampusSequence(
                allowHTTP: true, current: { true }, report: { reports.append($0) },
                observed: { _ in }, probe: { initial },
                authenticate: { stage in
                    visits.append(stage)
                    return stage == .first ? .login(.second) : .online
                })
            try await flow.run()
            let expected: [CampusGate] =
                initial == .online ? [] : (initial == .login(.second) ? [.second] : [.first, .second])
            #expect(visits == expected)
            #expect(reports.first == .checking)
        }
        var onlyFirst = [CampusGate]()
        try await CampusSequence(
            allowHTTP: false, current: { true }, report: { _ in }, observed: { _ in },
            probe: { .login(.first) },
            authenticate: {
                onlyFirst.append($0)
                return .online
            }
        ).run()
        #expect(onlyFirst == [.first])
    }

    @Test @MainActor func noSecondRequestAfterNetworkChangeOrMissingConsent() async {
        for consent in [false, true] {
            var current = true
            var visits = [CampusGate]()
            let flow = CampusSequence(
                allowHTTP: consent, current: { current }, report: { _ in }, observed: { _ in },
                probe: { .login(.first) },
                authenticate: { stage in
                    visits.append(stage)
                    if consent { current = false }
                    return .login(.second)
                })
            await #expect(throws: consent ? CampusIssue.changed : CampusIssue.needsHTTP) { try await flow.run() }
            #expect(visits == [.first])
        }
    }

    @Test @MainActor func wifiEventsUseTheSystemSelectors() {
        let monitor = CampusMonitor()
        for name in [
            "ssidDidChangeForWiFiInterfaceWithName:", "linkDidChangeForWiFiInterfaceWithName:",
            "powerStateDidChangeForWiFiInterfaceWithName:", "locationManagerDidChangeAuthorization:",
        ] {
            #expect(monitor.responds(to: NSSelectorFromString(name)))
        }
    }

    @Test @MainActor func bannerFitsEitherEdgeAndSecondaryDisplay() {
        for location in [0.0, -1728.0, 1728.0] {
            let display = CGRect(x: location, y: 0, width: 1728, height: 1040)
            for x in [display.minX, display.midX, display.maxX - 24] {
                let frame = CampusBanner.frame(
                    anchor: CGRect(x: x, y: 1040, width: 24, height: 24), visible: display)
                #expect(display.contains(frame))
                #expect(frame.maxY == 1033)
            }
        }
    }

    @Test @MainActor func upgradingHTTPRequiresOneConfirmationAndSurvivesRestart() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let context = ToolContext(
            descriptor: CampusTool.info, root: dir, journal: ActivityJournal(directory: dir), present: { _ in })
        var legacy = CampusSettings()
        legacy.hasAccount = true
        legacy.enabled = true
        legacy.allowHTTP = true
        try context.storage.write(legacy)
        let tool = CampusTool(context: context)
        #expect(tool.settings.needsCMCCConsent)
        #expect(!tool.settings.allowsHTTP(for: "CMCC-13513"))
        tool.setHTTP(true)
        let restarted = CampusTool(context: context)
        #expect(!restarted.settings.needsCMCCConsent)
        for ssid in CampusLink.names { #expect(restarted.settings.allowsHTTP(for: ssid)) }
        restarted.setHTTP(false)
        let off = CampusTool(context: context)
        #expect(off.isEnabled)
        for ssid in CampusLink.names { #expect(!off.settings.allowsHTTP(for: ssid)) }
    }

    @Test @MainActor func hostWiresCampusAndPreviewNeverStartsMonitoring() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let host = CatToolbox.Host(directory: dir, mock: "ready")
        host.start()
        let tool = try #require(host.registry.module("campus") as? CampusTool)
        #expect(!tool.isEnabled && !tool.authorized)
        var target: Destination?
        host.show = { target = $0 }
        tool.setEnabled(true)
        #expect(tool.showAccount && target == .tool("campus"))
        #expect(!tool.isEnabled)
        tool.setHTTP(true)
        #expect(!tool.settings.allowHTTP)
        tool.refresh(.wake)
        #expect(tool.status == .off)
        #expect(
            !FileManager.default.fileExists(
                atPath: dir.appendingPathComponent("Tools/campus/preferences.json").path))
    }
}
