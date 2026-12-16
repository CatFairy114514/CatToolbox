import Foundation

/// Synthetic markup for the school's capacity dialog. All addresses and
/// codes are local test data. Nothing is copied from a signed-in account.
enum DeviceDialogFixture: Sendable {
    case full, mixed, onlyBound, badPrompt, changed, repeated, disabled, online, offline, lostLink, noRemoval

    static func row(_ number: Int, bound: Bool = false) -> String {
        let mac = "02000000000\(number)"
        let ip = "10.1.1.\(number)"
        let method = bound ? "unbind_mac" : "logout"
        let label = bound ? "解除绑定" : "下线"
        return """
            <tr><td>\(number)</td><td>\(ip)</td><td>\(mac)</td><td>10:01</td>
            <td><button type="button" class="btn" data-ip="\(ip)" data-code="test-\(number)"
            onClick="loginverify.\(method)(this,'\(mac)')">\(label)</button></td></tr>
            """
    }

    var modal: String {
        """
        <div class="layui-layer layui-layer-dialog">
        <div class="layui-layer-title"><p>账号已超出最大登录数</p></div>
        <div class="layui-layer-content"><div><table>
        <thead><tr><th>序号</th><th>IP地址</th><th>MAC地址</th><th>上线时间</th><th>操作</th></tr></thead>
        <tbody>\(Self.row(1,bound:self == .onlyBound || self == .mixed))\(Self.row(2,bound:self == .onlyBound))</tbody>
        </table></div></div><div class="layui-layer-btn"><a class="layui-layer-btn0">关闭</a></div></div>
        """
    }

    func page(first: Bool) -> String {
        let prompt = self == .badPrompt ? "确定注销并解绑Mac" : "确定下线此终端"
        let success = !first && self != .repeated
        let change = self == .changed ? "document.querySelector('tbody button').dataset.code='new';" : ""
        let removal = self == .noRemoval ? "" : "btn.closest('tr').remove();"
        return """
            <title>上网登录页</title>
            <form name="f1" method="post"><input type="text" name="DDDDD"><input type="password" name="upass">
            <input type="button" name="0MKKey" value="登录" onclick="ee(1)"></form>
            <template id="modal">\(modal)</template>
            <script>
            window.login = {checkForm(){},init(){}};
            window.dr = {_jsonp(){}};
            async function ee() {
              await fetch('/signal-login');
              if (\(success)) { fetch('/signal-ok'); return; }
              document.body.append(document.getElementById('modal').content.cloneNode(true));
            }
            const loginverify = {
              unbind_mac() { fetch('/signal-wrong'); },
              logout(btn) {
                if (!confirm('\(prompt)')) return;
                fetch('/signal-out-' + btn.getAttribute('data-code')).then(() => {
                  setTimeout(()=> { \(removal) \(change) }, 330);
                });
              }
            };
            </script>
            """
    }
}
