#if DEBUG
    import AppKit
    import Foundation
    import Network
    import Testing
    import WebKit
    import os

    @testable import CatToolbox

    /// Every socket terminates on loopback. The simulated pages have no submit
    /// action, account storage or web access. Only boolean results are retained.
    private final class LocalPortal: Sendable {
        let listener: NWListener
        let gate: CampusGate
        let done = OSAllocatedUnfairLock(initialState: false)
        let origins = OSAllocatedUnfairLock(initialState: Set<String>())
        let submissions = OSAllocatedUnfairLock(initialState: 0)

        let dialog: DeviceDialogFixture?
        let guest: Bool
        let events = OSAllocatedUnfairLock(initialState: [String]())

        init(_ gate: CampusGate, dialog: DeviceDialogFixture? = nil, guest: Bool = false) throws {
            self.gate = gate
            self.dialog = dialog
            self.guest = guest
            let config = NWParameters.tcp
            config.requiredInterfaceType = .loopback
            config.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: config)
        }

        func start() async throws -> NWEndpoint.Port {
            let (state, continuation) = AsyncStream<NWListener.State>.makeStream()
            listener.stateUpdateHandler = { continuation.yield($0) }
            listener.newConnectionHandler = { [weak self] connection in
                Task { try? await self?.answer(connection) }
            }
            listener.start(queue: CampusStream.queue)
            CampusStream.queue.asyncAfter(deadline: .now() + 4) { continuation.finish() }
            for await value in state {
                if case .ready = value, let port = listener.port { return port }
                if case .failed = value { break }
            }
            throw CampusIssue.unavailable
        }

        func answer(_ connection: NWConnection) async throws {
            let socket = CampusStream(connection)
            defer { connection.cancel() }
            try await socket.start()
            CampusStream.queue.asyncAfter(deadline: .now() + 6) { [weak connection] in connection?.forceCancel() }
            var request = Data()
            while request.range(of: Data("\r\n\r\n".utf8)) == nil, request.count < 16384 {
                let (part, eof) = try await socket.read(upTo: 4096)
                request += part
                if eof { break }
            }
            let text = String(decoding: request, as: UTF8.self)
            let type: String
            let body: String
            if text.hasPrefix("GET /signal-out-") || text.hasPrefix("GET /signal-wrong ") {
                events.withLock { $0.append(String(text.split(separator: " ")[1])) }
                body = "ok"
                type = "text/plain"
            } else if text.hasPrefix("GET /signal-ok ") {
                done.withLock { $0 = true }
                body = "ok"
                type = "text/plain"
            } else if text.hasPrefix("GET /signal-login ") {
                submissions.withLock { $0 += 1 }
                body = "ok"
                type = "text/plain"
            } else if let dialog {
                type = "text/html"
                body = dialog.page(first: submissions.withLock { $0 } == 0)
            } else if text.hasPrefix("GET /template.js ") {
                type = "text/javascript"
                body = #"""
                    document.getElementById('login').hidden=false;
                    // Render the form a full second before installing its handler.
                    setTimeout(()=>{
                      window.login={checkForm(){},init(){}};
                      window.dr={_jsonp(){}};
                      window.ee=async function(){
                        await fetch('/signal-login');
                        setTimeout(()=>fetch('/signal-ok'), 360);
                      };
                    },1000);
                    """#
            } else if gate == .first
                && text.hasPrefix("GET /eportal/\(guest ? "guest" : "index").jsp?ssid=opaque&wlanuserip=token ")
            {
                events.withLock { $0.append("entry") }
                let target =
                    "http://10.30.45.4/portal/portal-main?sessionId=sample&userIp=10.0.0.1&ssid=\(guest ? "SDTEC-GUEST" : "SDTEC-CMCC")"
                try await socket.send(
                    Data(
                        "HTTP/1.1 302 Found\r\nLocation: \(target)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                            .utf8))
                return
            } else if gate == .first && text.hasPrefix("GET /portal/portal-main?") {
                events.withLock { $0.append("portal") }
                type = "text/html"
                let next = guest ? "guestAuthenticate" : "serviceSelection"
                body = """
                    <html><body><script>top.self.location.href='http://10.30.45.4/portal/entry/pc/\(next);flowParams=undefined;from='</script></body></html>
                    """
            } else if guest && text.hasPrefix("GET /portal/entry/pc/guestAuthenticate") {
                events.withLock { $0.append("guest") }
                type = "text/html"
                body = #"""
                    <app-pc-guest-authenticate>
                      <iframe src="/cas-sso/login?userIp=10.0.0.1&amp;ssid=SDTEC-GUEST"></iframe>
                    </app-pc-guest-authenticate>
                    """#
            } else if guest && text.hasPrefix("GET /cas-sso/login?") {
                events.withLock { $0.append("identity") }
                type = "text/html"
                body = #"""
                    <form onsubmit="fetch('/signal-wrong');return false"><input placeholder="访客授权码">
                      <button>立即登录</button></form>
                    <useless-visitor-switcher>
                      <button class="visitor-swticher" onclick="top.location='/portal/entry/pc/serviceSelection'">
                        <span>我是用户</span></button>
                    </useless-visitor-switcher>
                    """#
            } else if gate == .first {
                events.withLock {
                    $0.append(text.hasPrefix("GET /portal/entry/pc/serviceSelection") ? "service" : "wrong")
                }
                type = "text/html"
                body = #"""
                    <app-service-selection>
                      <h2>请选择服务</h2>
                      <div class="service-box"><span class="service">移动用户</span></div>
                      <div class="service-box" id="right"><span class="service">苏大网关</span></div>
                      <button>重新登录</button><button disabled class="button-6">确定</button>
                    </app-service-selection>
                    <script>
                    let box=document.getElementById('right'), ok=document.querySelector('.button-6');
                    box.onclick=()=>{box.classList.add('active-bg'); box.insertAdjacentHTML('beforeend', '<i nztype="check-circle">✓</i>');ok.disabled=false};
                    ok.onclick=()=>{if(box.classList.contains('active-bg'))fetch('/signal-ok')};
                    </script>
                    """#
            } else {
                type = "text/html"
                body = #"""
                    <title>上网登录页</title><form><input type="hidden" name="upass"></form>
                    <form name="f1" id="login" hidden method="post"><input type="text" name="DDDDD"><input type="password" name="upass">
                      <input type="button" name="0MKKey" value="登录" onclick="ee(1)"></form>
                    <script src="http://10.9.1.3:801/template.js"></script>
                    """#
            }
            let header =
                "HTTP/1.1 200 OK\r\nContent-Type: \(type); charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
            try await socket.send(Data((header + body).utf8))
        }
    }

    @Suite(.serialized)
    @MainActor
    struct CampusRelayTests {
        @Test(arguments: [CampusGate.first, .second])
        func isolatedBrowserRelayThroughServiceConfirmation(gate: CampusGate) async throws {
            try await runBrowserFlow(gate: gate, guest: false)
        }

        @Test func guestPortalUsesOnlyUserSwitcherAndNeverSubmitsVisitorCode() async throws {
            try await runBrowserFlow(gate: .first, guest: true)
        }

        private func runBrowserFlow(gate: CampusGate, guest: Bool) async throws {
            NSApplication.shared.setActivationPolicy(.prohibited)
            let server = try LocalPortal(gate, guest: guest)
            let port = try await server.start()
            defer { server.listener.cancel() }
            let relay = CampusRelay(testDial: { target in
                _ = server.origins.withLock { $0.insert("\(target.host):\(target.port)") }
                let stream = CampusStream(NWConnection(host: "127.0.0.1", port: port, using: .tcp))
                try await stream.start()
                return stream
            })
            let access = try await relay.start()
            let link = try #require(
                CampusLink(name: "en0", ssid: guest ? "SDTEC-GUEST" : "SDTEC-CMCC", address: "10.0.0.1"))
            let rules = try await CampusBrowser.rules(for: gate)
            let response = Data(
                "HTTP/1.0 200 OK\r\n\r\n<script>top.self.location.href='http://10.30.45.4/eportal/\(guest ? "guest" : "index").jsp?ssid=opaque&wlanuserip=token'</script>"
                    .utf8)
            guard case .first(let entry) = CampusHTTP.inspectPortal(response) else {
                Issue.record("Missing entry")
                await relay.stop()
                return
            }
            let browser = CampusBrowser(
                access: access, link: link, gate: gate, allowHTTP: true, rules: rules, current: { true },
                firstEntry: gate == .first ? entry : nil)
            let deadline = ContinuousClock.now.advanced(by: .seconds(9))
            var count = 0
            var clicks = 0
            let driver = CampusDriver(
                gate: gate, allowHTTP: true,
                check: { if .now > deadline { throw CampusIssue.timedOut } },
                account: {
                    count += 1
                    return CampusAccount(name: "fixture", password: "offline-only")!
                },
                reserve: { _ in clicks += 1 }, progress: { _ in },
                nextGate: {
                    if server.done.withLock({ $0 }) { return gate == .first ? .login(.second) : .online }
                    return nil
                })
            do {
                let result = try await driver.drive(browser)
                #expect(result == (gate == .first ? CampusReachability.login(.second) : .online))
            } catch {
                browser.close()
                await relay.stop()
                throw error
            }
            browser.close()
            await relay.stop()
            let expected = gate == .first ? 0 : 1
            #expect(count == expected && clicks == expected)
            #expect(server.submissions.withLock { $0 } == expected)
            let origins = server.origins.withLock { $0 }
            #expect(origins.contains("10.9.1.3:80") == (gate == .second))
            if gate == .first {
                let expectedPages =
                    guest ? ["entry", "portal", "guest", "identity", "service"] : ["entry", "portal", "service"]
                #expect(server.events.withLock { $0 } == expectedPages)
            }
            #expect(origins.contains(gate == .first ? "10.30.45.4:80" : "10.9.1.3:801"))
        }

        @Test func clearsBothDevicesThenRetriesOnlyTheSecondGate() async throws {
            try await verifyRecovery(.full)
        }

        @Test(arguments: [
            DeviceDialogFixture.mixed, .onlyBound, .badPrompt, .changed, .repeated, .disabled,
            .online, .offline, .lostLink, .noRemoval,
        ])
        func capacityRecoveryStopsOnUnverifiedChanges(_ fixture: DeviceDialogFixture) async throws {
            try await verifyRecovery(fixture)
        }

        private func verifyRecovery(_ fixture: DeviceDialogFixture) async throws {
            NSApplication.shared.setActivationPolicy(.prohibited)
            let server = try LocalPortal(.second, dialog: fixture)
            let port = try await server.start()
            defer { server.listener.cancel() }
            let relay = CampusRelay(testDial: { _ in
                let stream = CampusStream(NWConnection(host: "127.0.0.1", port: port, using: .tcp))
                try await stream.start()
                return stream
            })
            let access = try await relay.start()
            let link = try #require(CampusLink(name: "en0", ssid: "CMCC-13511", address: "10.0.0.1"))
            let rules = try await CampusBrowser.rules(for: .second)
            let browser = CampusBrowser(
                access: access, link: link, gate: .second, allowHTTP: true, rules: rules, current: { true })
            let deadline = ContinuousClock.now.advanced(by: .seconds(21))
            var attempts = CampusAttempts()
            var releases = 0
            var events = [CampusProgress]()
            let recovery = CampusLimitRecovery(
                permitted: {
                    attempts.reserved == .second && fixture != .disabled
                        && !(fixture == .lostLink && releases > 0)
                },
                probe: {
                    if fixture == .online { return .online }
                    if fixture == .offline { return .unknown }
                    return .login(.second)
                }, released: { releases += 1 })
            let driver = CampusDriver(
                gate: .second, allowHTTP: true,
                check: {
                    if .now > deadline { throw CampusIssue.timedOut }
                },
                account: { CampusAccount(name: "fixture", password: "test-only")! },
                reserve: { try attempts.reserve($0) }, progress: { events.append($0) },
                nextGate: { server.done.withLock { $0 } ? .online : nil }, recovery: recovery)
            var outcome: CampusReachability?
            var problem: CampusIssue?
            do { outcome = try await driver.drive(browser) } catch {
                problem = error as? CampusIssue ?? .unexpected
            }
            browser.close()
            await relay.stop()
            let expected: CampusIssue? =
                switch fixture {
                case .full, .mixed, .online: nil
                case .lostLink, .repeated, .disabled: .deviceLimit
                case .changed, .badPrompt, .noRemoval: .releaseFailed
                case .onlyBound: .boundDevices
                case .offline: .unavailable
                }
            #expect(problem == expected)
            #expect(outcome == (expected == nil ? .online : nil))
            let requests = server.events.withLock { $0 }
            let expectedRequests: [String] =
                switch fixture {
                case .full, .repeated: ["/signal-out-test-1", "/signal-out-test-2"]
                case .mixed: ["/signal-out-test-2"]
                case .changed, .lostLink, .noRemoval: ["/signal-out-test-1"]
                default: []
                }
            #expect(requests == expectedRequests)
            #expect(releases == (fixture == .changed || fixture == .noRemoval ? 0 : expectedRequests.count))
            let retry = fixture == .full || fixture == .mixed || fixture == .repeated
            #expect(server.submissions.withLock { $0 } == (retry ? 2 : 1))
            #expect(events.filter { $0 == .retrying }.count == (retry ? 1 : 0))
            #expect(attempts.reserved == .second)
        }

        @Test func rejectsNoAuthAndOffListClients() async throws {
            let called = OSAllocatedUnfairLock(initialState: false)
            let relay = CampusRelay(testDial: { _ in
                called.withLock { $0 = true }
                throw CampusIssue.blocked
            })
            let access = try await relay.start()
            let bare = CampusStream(NWConnection(host: "127.0.0.1", port: access.port, using: .tcp))
            try await bare.start()
            try await bare.send(Data([5, 1, 0]))
            let response = try? await bare.exact(2)
            #expect(response == nil)
            bare.close()
            let socket = CampusStream(NWConnection(host: "127.0.0.1", port: access.port, using: .tcp))
            try await socket.start()
            try await socket.send(Data([5, 1, 2]))
            #expect(try await socket.exact(2) == [5, 2])
            var auth = Data([1, UInt8(access.user.utf8.count)]) + Data(access.user.utf8)
            auth.append(UInt8(access.key.utf8.count))
            auth.append(Data(access.key.utf8))
            try await socket.send(auth)
            #expect(try await socket.exact(2) == [1, 0])
            try await socket.send(Data([5, 1, 0, 1, 127, 0, 0, 1, 0, 80]))
            let reply = try? await socket.exact(10)
            #expect(reply == nil || reply?[1] != 0)
            socket.close()
            await relay.stop()
            #expect(!called.withLock { $0 })
        }
    }
#endif
