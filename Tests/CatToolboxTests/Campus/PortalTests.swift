import AppKit
import Foundation
import Testing
import WebKit

@testable import CatToolbox

/// Real, off-screen WebKit; synthetic HTML only. No credentials, navigation,
/// external resources, live portal actions or system network settings.
@Suite(.serialized)
@MainActor
struct CampusPortalTests {
    private let sso = "https://sso.tec.suda.edu.cn/login"
    private let choice = "http://10.30.45.4/portal/entry/pc/serviceSelection;flowParams=undefined;from="
    private let gateway = "http://10.9.1.3/"
    private let example = CampusAccount(name: "fixture", password: "only-test-'\u{22}测试\\")!
    private let drcom = #"""
        <title>上网登录页</title>
        <form name=f0><input type=hidden name=DDDDD><input type=hidden name=upass></form>
        <form method=post name=f1 action="">
        <input type=button value="登录" name="0MKKey" onclick="ee(1)">
        <input type=text name=DDDDD><input type=password name=upass>
        <input type=text name=captcha hidden><input type=checkbox name=checkPerceive checked>
        <input type=reset value="重置"></form>
        <form name=form1></form>
        <script>
        window.login={checkForm(){},init(){}};
        window.dr={_jsonp(){}};
        function ee(){document.body.dataset.logins=1+Number(document.body.dataset.logins||0)}
        </script>
        """#
    private let login = #"""
        <form action="/login" method="post"><input name="username"><input type="password" name="password">
        <input type="text" hidden name="captchaCode">
        <input type="button" value="登 录" onclick="document.body.dataset.sent=1"></form>
        """#

    private func page(_ url: String, _ html: String) async throws -> WKWebView {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 740), configuration: config)
        let policy =
            #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">"#
        view.loadHTMLString("<!doctype html><meta charset=utf-8>" + policy + html, baseURL: URL(string: url))
        for _ in 0..<160 {
            try await Task.sleep(for: .milliseconds(25))
            if !view.isLoading, view.url != nil { return view }
        }
        throw CampusIssue.timedOut
    }

    private func action(
        _ web: WKWebView, _ command: CampusAction = .inspect,
        after: Bool = false, http: Bool = true
    ) async throws -> CampusPage {
        try await CampusBrowser.evaluate(
            web: web, action: command, afterDrcom: after, allowHTTP: http,
            account: [.loginSSO, .loginDrcom].contains(command) ? example : nil)
    }

    private func verify(_ web: WKWebView, _ condition: String) async throws -> Bool {
        try await web.evaluateJavaScript(condition) as? Bool == true
    }

    @Test func ssoOnlyOnHTTPS() async throws {
        let view = try await page(sso, login)
        #expect(try await action(view) == .sso)
        #expect(try await action(view, .loginSSO) == .submitted)
        #expect(
            try await verify(
                view,
                "document.body.dataset.sent==='1' && document.querySelector('[name=username]').value==='fixture'")
        )
        let bad = try await page(sso, login.replacingOccurrences(of: "/login", with: "http://10.30.45.4/login"))
        #expect(try await action(bad, .loginSSO) == .blocked)
        let overHTTP = try await page("http://sso.tec.suda.edu.cn/login", login)
        #expect(try await action(overHTTP, .loginSSO) == .blocked)
        let captcha = try await page(sso, login.replacingOccurrences(of: " hidden", with: ""))
        #expect(try await action(captcha, .loginSSO) == .challenge)
        #expect(try await verify(captcha, "document.querySelector('[name=password]').value===''"))
    }

    @Test func gatewayCardAndWrongProvider() async throws {
        let html = #"""
            <h2>请选择服务</h2>
            <div><button id=operator aria-pressed=true>移动用户</button>
            <button id=right aria-pressed=false onclick="this.setAttribute('aria-pressed','true');document.getElementById('operator').setAttribute('aria-pressed','false')"><span>苏大网关</span></button></div>
            <button onclick="document.body.dataset.retry=1">重新登录</button>
            <button onclick="document.body.dataset.confirmed=1"><span>确 定</span></button>
            """#
        let view = try await page(choice, html)
        #expect(try await action(view) == .gateway)
        #expect(try await action(view, .confirmGateway) == .ambiguous)
        #expect(try await action(view, .chooseGateway) == .chosen)
        #expect(try await action(view) == .gatewayReady)
        #expect(try await action(view, .confirmGateway) == .confirmed)
        #expect(try await verify(view, "document.body.dataset.confirmed==='1' && !document.body.dataset.retry"))
        let conflicting = try await page(
            choice, html.replacingOccurrences(of: "aria-pressed=false", with: "aria-pressed=true"))
        #expect(try await action(conflicting) == .ambiguous)
        let duplicate = try await page(choice, html + "<div>苏大网关</div>")
        #expect(try await action(duplicate) == .ambiguous)
    }

    @Test func observedAngularCardsRequireMarkIconAndEnabledButton() async throws {
        let html = #"""
            <app-service-selection>
              <div id="relationInfo">
                <div class="service-box active-bg"><span class="service">移动用户</span><i nztype="check-circle">✓</i></div>
                <div class="service-box" id="right"><span class="service">苏大网关</span></div>
              </div>
              <div class="footer"><button class="button-3">重新登录</button>
                <button class="button-6" disabled onclick="document.body.dataset.confirmed=1">确 定</button>
              </div>
            </app-service-selection>
            <script>
            document.querySelector('#right').onclick=function(){
               document.querySelector('.active-bg').classList.remove('active-bg');
               this.classList.add('active-bg');
               document.querySelector('i').remove();
            }
            </script>
            """#
        let view = try await page(choice, html)
        #expect(try await action(view) == .gateway)
        #expect(try await action(view, .chooseGateway) == .chosen)
        #expect(try await action(view) == .waiting)
        _ = try await view.evaluateJavaScript(
            #"document.querySelector('#right').insertAdjacentHTML('beforeend','<i nztype="check-circle" aria-hidden="true">✓</i>')"#
        )
        #expect(try await action(view) == .waiting)
        _ = try await view.evaluateJavaScript("document.querySelector('.button-6').disabled=false")
        #expect(try await action(view) == .gatewayReady)
        #expect(try await action(view, .confirmGateway) == .confirmed)
        #expect(try await verify(view, "document.body.dataset.confirmed==='1'"))
    }

    @Test func secondGateUsesOneDirectLoginAndWaitsForInternet() async throws {
        let view = try await page(gateway, drcom)
        #expect(try await action(view, .loginDrcom, http: false) == .blocked)
        #expect(try await action(view) == .drcom)
        #expect(try await action(view, .loginDrcom) == .submitted)
        #expect(try await action(view, after: true) == .waiting)
        #expect(try await action(view, after: true) == .waiting)
        #expect(
            try await verify(
                view,
                "document.body.dataset.logins==='1' && document.forms.f0.upass.value==='' && document.forms.f1.checkPerceive.checked && document.forms.f1.DDDDD.value==='fixture'"
            ))
    }

    @Test func visibleFormDoesNotConsumeALoginBeforeTheGatewayScriptIsReady() async throws {
        let view = try await page(
            gateway, drcom.replacingOccurrences(of: "function ee()", with: "function late()"))
        #expect(try await action(view) == .waiting)
        #expect(try await action(view, .loginDrcom) == .waiting)
        #expect(
            try await verify(
                view,
                "!document.forms.f1.DDDDD.value && !document.forms.f1.upass.value && !document.body.dataset.logins"
            ))
        _ = try await view.evaluateJavaScript("window.ee=window.late;true")
        #expect(try await action(view) == .drcom)
        #expect(try await action(view, .loginDrcom) == .submitted)
        #expect(try await verify(view, "document.body.dataset.logins==='1'"))
    }

    @Test func secondGateDoesNotClickProviderOrConfirmation() async throws {
        let extra = #"""
            <section class="boxy-wrapper" onclick="document.body.dataset.other='1'">
              <label><input type=radio name=isp>校园用户</label>
              <label><input type=radio name=isp>校园电信</label>
              <button>确认</button>
            </section>
            """#
        let view = try await page(gateway, drcom + extra)
        #expect(try await action(view, .loginDrcom) == .submitted)
        #expect(try await action(view, after: true) == .waiting)
        #expect(try await verify(view, "document.body.dataset.logins==='1' && !document.body.dataset.other"))
        let provider = try await page(
            gateway, drcom + "<select name=ISP_select><option selected>校园电信</option></select>")
        #expect(try await action(provider, .loginDrcom) == .ambiguous)
        let removed = try await page(gateway, "<title>注销页</title><button onclick='alert()'>注销</button>")
        #expect(try await action(removed, .loginDrcom) == .online)
    }

    @Test func distinguishesExplicitCredentialAndGatewayErrorsFromLoginPageText() async throws {
        let invalid = try await page(sso, "<div class='layui-layer-content'>用户不存在(未激活)或密码不正确！</div>")
        #expect(try await action(invalid) == .invalidAccount)
        let timeout = try await page(gateway, "<div id='message'>Radius认证超时</div>")
        #expect(try await action(timeout, after: true) == .gatewayUnavailable)
        let template = try await page(gateway, drcom + "<div hidden id='message'>密码不正确</div>")
        #expect(try await action(template) == .drcom)
    }

    @Test func capacityDialogPrecedesLogoutButCannotActAlone() async throws {
        let modal = DeviceDialogFixture.full.modal
        let web = try await page(gateway, modal + "<div id='message'>登录失败</div>")
        #expect(try await action(web, after: true) == .deviceLimit)
        #expect(try await action(web, .loginDrcom) == .deviceLimit)
        #expect(try await action(web, after: true) == .deviceLimit)
        #expect(try await verify(web, "document.querySelectorAll('tbody tr').length===2"))
        let generic = try await page(gateway, "<div id='message'>流量已达上限</div>")
        #expect(try await action(generic, after: true) == .rejected)
        let bare = try await page(gateway, "<div id='message'>登录超过人数限制</div>")
        #expect(try await action(bare, after: true) == .deviceLimit)
        let captcha = try await page(gateway, modal + "<input name='captcha'>")
        #expect(try await action(captcha, after: true) == .challenge)
    }

    @Test func deviceListChecksEntireDialogBeforeClicking() async throws {
        let modal = DeviceDialogFixture.full.modal
        func prepare(_ url: String, _ body: String) async throws -> String {
            let web = try await page(url, body)
            let reply = try await web.callAsyncJavaScript(
                CampusDeviceList.script, arguments: ["command": "prepare"], in: nil, contentWorld: .defaultClient)
            return reply as? String ?? ""
        }
        #expect(try await prepare(gateway, modal) == "ready")
        #expect(try await prepare(gateway, DeviceDialogFixture.onlyBound.modal) == "bound")
        for url in [sso, choice, "http://10.9.1.3:801/eportal/", "http://10.9.1.3/F.htm"] {
            #expect(try await prepare(url, modal) == "unsafe")
        }
        for html in [
            modal + modal,
            modal.replacingOccurrences(of: "账号已超出最大登录数", with: "在线设备管理"),
            modal.replacingOccurrences(of: "账号已超出最大登录数", with: "账号已超出最大登录数，立即解绑"),
            modal.replacingOccurrences(of: "下线", with: "解除绑定"),
            modal.replacingOccurrences(of: "loginverify.logout", with: "loginverify.unbind_mac"),
            modal.replacingOccurrences(of: "data-ip=\"10.1.1.2\"", with: "data-ip=\"10.2.2.1\""),
            modal.replacingOccurrences(of: "test-2", with: "test-2\" disabled=\"disabled"),
            modal.replacingOccurrences(of: "<tbody>", with: "<tbody>" + DeviceDialogFixture.row(3)),
            modal.replacingOccurrences(of: "MAC地址", with: "手机号码"),
            modal.replacingOccurrences(of: "020000000002')", with: "020000000003')"),
            modal.replacingOccurrences(of: "020000000002')", with: "020000000002');other()"),
            modal.replacingOccurrences(of: "<button", with: "<button hidden"),
            modal.replacingOccurrences(of: DeviceDialogFixture.row(2), with: DeviceDialogFixture.row(1)),
            modal + "<input name='captcha'>",
        ] {
            #expect(try await prepare(gateway, html) == "unsafe")
        }
    }

    @Test func contentBlockersCompile() async throws {
        for gate in [CampusGate.first, .second] {
            let rules = try await CampusBrowser.rules(for: gate)
            #expect(!rules.identifier.isEmpty)
        }
    }
}
