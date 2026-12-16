import Foundation
import WebKit

/// A web view that is never added to a window or to the user's browser profile.
/// It receives a fresh cookie jar and authenticated Wi-Fi transport for each gate.
@MainActor
final class CampusBrowser: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let web: WKWebView
    private let link: CampusLink
    private let gate: CampusGate
    private let allowHTTP: Bool
    private let current: @Sendable () -> Bool
    private(set) var failure: CampusIssue?
    private var navigation: CampusNavigation
    private(set) var refusal: CampusPolicy.Refusal?
    private var loaded = false
    private var stopped = false
    private var submittedToGateway = false
    private var confirmRelease: (() -> Bool)?
    private var releaseConfirmed = false

    static func rules(for gate: CampusGate) async throws -> WKContentRuleList {
        // Restrict subresources as well as main-frame navigation. Never allow an
        // HTTP script into the HTTPS login document, including through a redirect.
        let allow =
            gate == .first
            ? [
                #"^http://10\.30\.45\.4(:80)?/"#,
                #"^http://10\.9\.1\.3(:80)?/$"#,
                #"^https://sso\.tec\.suda\.edu\.cn(:443)?/"#,
            ]
            : [
                #"^http://10\.9\.1\.3(:80)?/"#,
                #"^http://10\.9\.1\.3:801/"#,
            ]
        var rules: [[[String: String]]] = []
        func add(_ pattern: String, _ action: String) {
            rules.append([["url-filter": pattern], ["type": action]])
        }
        add(".*", "block")
        for url in allow { add(url, "ignore-previous-rules") }
        add("^data:image/", "ignore-previous-rules")
        let objects = rules.map { ["trigger": $0[0], "action": $0[1]] }
        let bytes = try JSONSerialization.data(withJSONObject: objects)
        guard let store = WKContentRuleListStore.default(),
            let list = try await store.compileContentRuleList(
                forIdentifier: "cat-campus-1-" + gate.rawValue,
                encodedContentRuleList: String(decoding: bytes, as: UTF8.self))
        else { throw CampusIssue.blocked }
        return list
    }

    init(
        access: CampusRelay.Access, link: CampusLink, gate: CampusGate, allowHTTP: Bool,
        rules: WKContentRuleList, current: @escaping @Sendable () -> Bool, firstEntry: URL? = nil
    ) {
        let store = WKWebsiteDataStore.nonPersistent()
        store.proxyConfigurations = [access.proxy()]
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.userContentController.add(rules)
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        navigation = CampusNavigation(gate: gate, link: link, firstEntry: firstEntry)
        self.link = link
        self.gate = gate
        self.allowHTTP = allowHTTP
        self.current = current
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsLinkPreview = false
        web.allowsBackForwardNavigationGestures = false
    }

    func open() throws {
        guard !stopped, current() else { throw CampusIssue.changed }
        guard gate == .first || allowHTTP else { throw CampusIssue.needsHTTP }
        guard let target = navigation.startURL else { throw CampusIssue.navigation(gate, .entry) }
        if let reason = navigation.refusal(target) { throw CampusIssue.navigation(gate, reason) }
        let request = URLRequest(
            url: target, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 16)
        loaded = false
        submittedToGateway = false
        web.load(request)
    }

    func close() {
        stopped = true
        confirmRelease = nil
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
    }

    static func evaluate(
        web: WKWebView, action: CampusAction, afterDrcom: Bool, allowHTTP: Bool,
        account: CampusAccount? = nil
    ) async throws -> CampusPage {
        // Dr.COM makes the form visible before it loads the JavaScript that
        // handles the click. Check only a Boolean in the page world. No account
        // or form data ever passes through this check.
        var gatewayReady = false
        if !afterDrcom, allowHTTP, action == .inspect || action == .loginDrcom,
            let url = web.url, url.host == "10.9.1.3", url.scheme == "http", url.port ?? 80 == 80, url.path == "/"
        {
            let ready = try await web.callAsyncJavaScript(
                #"""
                return location.origin === "http://10.9.1.3" && location.pathname === "/" &&
                  document.readyState === "complete" && typeof window.ee === "function" &&
                  typeof window.login?.checkForm === "function" && typeof window.login?.init === "function" &&
                  typeof window.dr?._jsonp === "function";
                """#, arguments: [:], in: nil, contentWorld: .page)
            try Task.checkCancellation()
            guard web.url == url else { return .waiting }
            gatewayReady = (ready as? Bool) == true
        }
        let arguments: [String: Any] = [
            "action": action.rawValue, "afterDrcom": afterDrcom, "allowHTTP": allowHTTP,
            "gatewayReady": gatewayReady,
            "username": account?.name ?? "", "password": account?.password ?? "",
        ]
        let result = try await web.callAsyncJavaScript(
            CampusDOM.script, arguments: arguments,
            in: nil, contentWorld: .defaultClient)
        guard let tag = result as? String, let state = CampusPage(rawValue: tag) else {
            throw CampusIssue.unexpected
        }
        return state
    }

    func perform(_ action: CampusAction, submitted: Bool, account: CampusAccount? = nil) async throws
        -> CampusPage
    {
        try Task.checkCancellation()
        guard !stopped, current() else { throw CampusIssue.changed }
        if let failure { throw failure }
        guard loaded, let url = web.url else { return .waiting }
        if let reason = navigation.refusal(url) {
            refusal = reason
            throw CampusIssue.blocked
        }
        if navigation.needsConfirmation {
            guard action == .inspect else { throw CampusIssue.navigation(gate, .unverified) }
            return .waiting
        }
        if action == .chooseUser {
            guard gate == .first, link.ssid == "SDTEC-GUEST", account == nil, !submitted,
                url.host == "10.30.45.4",
                url.path.split(separator: ";").first == "/portal/entry/pc/guestAuthenticate"
            else { throw CampusIssue.blocked }
        }
        if action == .loginSSO {
            guard gate == .first, url.host == "sso.tec.suda.edu.cn", url.path == "/login" else {
                throw CampusIssue.blocked
            }
        }
        if action == .loginDrcom {
            guard gate == .second, allowHTTP, url.host == "10.9.1.3", url.port ?? 80 == 80,
                url.path == "/"
            else { throw CampusIssue.blocked }
        }
        do {
            let result = try await Self.evaluate(
                web: web, action: action,
                afterDrcom: submitted && gate == .second && action != .loginDrcom,
                allowHTTP: gate == .second && allowHTTP, account: account)
            guard !stopped, current() else { throw CampusIssue.changed }
            if result == .blocked { refusal = .form }
            if action == .loginDrcom && result == .submitted { submittedToGateway = true }
            return result
        } catch let issue as CampusIssue {
            throw issue
        } catch {
            // A same-click navigation can destroy the JS context before it
            // replies. The state machine has already reserved that action.
            if !loaded || web.isLoading || web.url != url { return .waiting }
            throw CampusIssue.unexpected
        }
    }

    // The only exception to rejecting confirmation dialogs is synchronous
    // with a verified row click, for one main-frame prompt in this exact tab.
    private func canManageDevices() -> Bool {
        guard !stopped, loaded, failure == nil, current(), submittedToGateway,
            gate == .second, allowHTTP, let url = web.url,
            url.host == "10.9.1.3", url.port ?? 80 == 80,
            ["/", "/1.htm", "/2.htm"].contains(url.path),
            CampusPolicy.accepts(url, gate: .second, link: link)
        else { return false }
        return true
    }

    func devices(_ command: CampusDeviceList.Command, permitted: @escaping () -> Bool) async throws
        -> CampusDeviceList.State
    {
        try Task.checkCancellation()
        guard permitted(), canManageDevices(), confirmRelease == nil else { throw CampusIssue.releaseFailed }
        let location = web.url
        if command == .release {
            releaseConfirmed = false
            confirmRelease = permitted
        }
        defer { confirmRelease = nil }
        let value = try? await web.callAsyncJavaScript(
            CampusDeviceList.script, arguments: ["command": command.rawValue],
            in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        guard permitted(), canManageDevices(), location == web.url, let tag = value as? String,
            let state = CampusDeviceList.State(rawValue: tag), state != .unsafe,
            command != .release || (state == .clicked && releaseConfirmed)
        else { throw CampusIssue.releaseFailed }
        return state
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async
        -> WKNavigationActionPolicy
    {
        guard !stopped, current() else {
            failure = .changed
            return .cancel
        }
        guard let frame = action.targetFrame, !action.shouldPerformDownload else {
            return .cancel
        }
        if !frame.isMainFrame {
            guard let url = action.request.url, let method = action.request.httpMethod,
                navigation.allowsIdentityFrame(parent: webView.url, child: url, method: method)
            else { return .cancel }
            return .allow
        }
        guard let url = action.request.url, let method = action.request.httpMethod else {
            refusal = .destination
            failure = .blocked
            return .cancel
        }
        if let reason = navigation.refusal(url, method: method) {
            refusal = reason
            failure = .blocked
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async
        -> WKNavigationResponsePolicy
    {
        if !response.isForMainFrame {
            guard !stopped, current(), response.canShowMIMEType, let url = response.response.url,
                navigation.allowsIdentityFrame(parent: webView.url, child: url, method: "GET")
            else { return .cancel }
            return .allow
        }
        guard !stopped, current(), response.canShowMIMEType,
            let url = response.response.url
        else {
            refusal = .response
            failure = .blocked
            return .cancel
        }
        if let reason = navigation.refusal(url) {
            refusal = reason
            failure = .blocked
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?)
    {
        // No custom certificate trust and no HTTP Basic/NTLM credential fallback.
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            return (.performDefaultHandling, nil)
        }
        return (.cancelAuthenticationChallenge, nil)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { loaded = false }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let url = webView.url else { return }
        self.navigation.committed(url)
        loaded = true
    }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        fail(error)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }
    private func fail(_ error: Error) {
        guard !stopped, failure == nil, (error as NSError).code != NSURLErrorCancelled else { return }
        failure = .unavailable
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failure = .unavailable }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        if message.contains("验证码") {
            failure = .challenge
        } else if message.contains("账号已超出最大登录数") {
            failure = .deviceLimit
        } else if ["网络错误", "认证方法调用出现异常", "获取终端用户IP失败", "认证超时", "系统繁忙"].contains(where: message.contains) {
            failure = .gatewayUnavailable
        } else if ["密码不正确", "密码错误", "账号或密码不对"].contains(where: message.contains) {
            failure = .invalidAccount
        } else {
            failure = .rejected
        }
    }
    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        let permitted = confirmRelease
        confirmRelease = nil
        guard webView === web, permitted?() == true, !releaseConfirmed, canManageDevices(),
            frame.isMainFrame, frame.securityOrigin.protocol == "http",
            frame.securityOrigin.host == "10.9.1.3", [0, 80].contains(frame.securityOrigin.port),
            CampusDeviceList.acceptsPrompt(message)
        else {
            failure = permitted == nil ? .challenge : .releaseFailed
            return false
        }
        releaseConfirmed = true
        return true
    }
    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?, initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        failure = .challenge
        return nil
    }
}
