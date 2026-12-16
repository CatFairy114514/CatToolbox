import Foundation

/// The school's Dr.COM page puts logout and permanent MAC unbinding in the
/// same column. Only handle the specific post-login capacity dialog, never
/// the normal online page. Device details stay in WebKit's isolated world.
enum CampusDeviceList {
    enum Command: String { case prepare, release, observe }
    enum State: String { case ready, bound, clicked, waiting, complete, unsafe }

    static func acceptsPrompt(_ message: String) -> Bool {
        ["确定下线此终端", "确定下线此终端？", "确定下线此终端?"]
            .contains(message.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static let script = #"""
        "use strict";
        const loc = new URL(location.href);
        if (window.top !== window || loc.username || loc.password ||
            loc.origin !== "http://10.9.1.3" || !["/", "/1.htm", "/2.htm"].includes(loc.pathname)) return "unsafe";
        const clean = s => (s || "").replace(/[\s\u200B\uFEFF]+/g,"");
        const text = e => clean(e.innerText);
        const visible = e => e && !e.closest("[hidden],[inert],[aria-hidden=true]") &&
          e.getClientRects().length && (!e.checkVisibility ||
          e.checkVisibility({opacityProperty:true, visibilityProperty:true, checkOpacity:true, checkVisibilityCSS:true}));
        const all = (el, selector) => Array.from(el.querySelectorAll(selector));
        const only = (el, selector) => {
          const items = all(el, selector);
          return items.length === 1 && visible(items[0]) ? items[0] : null;
        };
        const layers = all(document, ".layui-layer").filter(visible);
        if (layers.length !== 1) return "unsafe";
        const layer = layers[0], title = only(layer,".layui-layer-title"), content = only(layer,".layui-layer-content");
        if (!title || text(title) !== "账号已超出最大登录数" || !content) return "unsafe";
        if (all(document, 'input[name=captchaCode],input[name=captcha],input[autocomplete=one-time-code],input[name=otp],.geetest_panel')
            .some(visible)) return "unsafe";
        const table = only(content, "table");
        if (!table || !table.tHead || table.tHead.rows.length !== 1 || table.tBodies.length !== 1 ||
            Array.from(table.tHead.rows[0].cells, text).join("|") !== "序号|IP地址|MAC地址|上线时间|操作") return "unsafe";
        const rows = Array.from(table.tBodies[0].rows);
        const key = Symbol.for("CatToolbox.Campus.DeviceList");
        const read = row => {
          if (!visible(row) || row.cells.length !== 5 || all(row, "button,a,input,[role=button]").length !== 1) return null;
          const button = only(row.cells[4], "button.btn[type=button][data-ip][data-code]");
          if (!button || button.closest(':disabled,[aria-disabled=true]') || getComputedStyle(button).pointerEvents === "none") return null;
          const ip = row.cells[1].innerText.trim(), mac = row.cells[2].innerText.trim().toUpperCase();
          if (!/^(?:\d{1,3}\.){3}\d{1,3}$/.test(ip) || ip.split(".").some(n => Number(n)>255) ||
              ip !== button.getAttribute("data-ip") || !/^[0-9A-F]{2}(?:[:-]?[0-9A-F]{2}){5}$/.test(mac)) return null;
          const label = text(button);
          const handler = (button.getAttribute("onclick") || "").trim();
          const match = /^loginverify\.(logout|unbind_mac)\(\s*this\s*,\s*(['"])([0-9a-fA-F:-]+)\2\s*\)\s*;?$/.exec(handler);
          if (!match || match[3].toUpperCase() !== mac ||
              label !== (match[1] === "logout" ? "下线" : "解除绑定")) return null;
          return {row, button, label, ip, mac, handler, code:button.getAttribute("data-code"), cells:text(row)};
        };
        // Snapshot only the original two-slot account list. A changed target,
        // a replaced dialog or a new arrival must never be acted on.
        if (command === "prepare") {
          if (globalThis[key] || !rows.length || rows.length > 2) return "unsafe";
          const items = rows.map(read);
          if (items.some(item => !item) || new Set(items.map(item => item.ip+"|"+item.mac)).size !== items.length)
              return "unsafe";
          if (!items.some(item => item.label === "下线")) return "bound";
          globalThis[key] = {layer, table, items, pending:null};
          return "ready";
        }
        const state = globalThis[key];
        if (!state || state.layer !== layer || state.table !== table) return "unsafe";
        const pending = state.pending;
        if (command === "observe" && !pending || command === "release" && pending) return "unsafe";
        const removed = pending && !pending.row.isConnected;
        const expected = state.items.filter(item => !removed || item !== pending);
        if (expected.length !== rows.length || expected.some((item, i) => {
          const actual = read(rows[i]);
          return !actual || Object.keys(item).some(name => actual[name] !== item[name]);
        })) return "unsafe";
        if (command === "observe") {
          if (!removed) return "waiting";
          state.items = expected;
          state.pending = null;
          return expected.some(item => item.label === "下线") ? "ready" : "complete";
        }
        if (command !== "release") return "unsafe";
        const target = expected.find(item => item.label === "下线");
        if (!target) return "unsafe";
        state.pending = target;
        target.button.click();
        return "clicked";
        """#
}

/// Called only after a credential submission that was explicitly refused for
/// capacity. Never hold device identifiers outside the page. The original
/// credential reservation stays on disk through cleanup and the single retry.
@MainActor
struct CampusLimitRecovery {
    let permitted: () -> Bool
    let probe: () async -> CampusReachability
    let released: () -> Void

    enum Result { case online, retrySecondGate }

    func run(in page: CampusBrowser) async throws -> Result {
        try ensurePermitted()
        let initial = try await page.devices(.prepare, permitted: permitted)
        if initial == .bound { throw CampusIssue.boundDevices }
        guard initial == .ready else { throw CampusIssue.deviceLimit }
        if try await online() { return .online }
        for _ in 0..<2 {
            try ensurePermitted()
            guard try await page.devices(.release, permitted: permitted) == .clicked else {
                throw CampusIssue.releaseFailed
            }
            // The gateway only removes a row after a successful reply and a
            // two-second animation. A timeout or missing modal is not success.
            let deadline = ContinuousClock.now.advanced(by: .seconds(9))
            var state = CampusDeviceList.State.waiting
            while state == .waiting && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(240))
                try ensurePermitted()
                state = try await page.devices(.observe, permitted: permitted)
            }
            guard state == .ready || state == .complete else { throw CampusIssue.releaseFailed }
            try ensurePermitted()
            released()
            if try await online() { return .online }
            if state == .complete { return .retrySecondGate }
        }
        throw CampusIssue.releaseFailed
    }

    private func ensurePermitted() throws {
        try Task.checkCancellation()
        guard permitted() else { throw CampusIssue.deviceLimit }
    }

    private func online() async throws -> Bool {
        try ensurePermitted()
        let state = await probe()
        try ensurePermitted()
        switch state {
        case .online: return true
        case .login(.second): return false
        case .login(.first), .unknown: throw CampusIssue.unavailable
        }
    }
}
