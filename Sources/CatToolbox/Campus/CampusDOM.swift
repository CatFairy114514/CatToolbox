import Foundation

enum CampusPage: String, Sendable {
    case waiting, guest, sso, drcom, gateway, gatewayReady
    case submitted, chosen, confirmed, finish, online, challenge, rejected, blocked, ambiguous, deviceLimit
    case invalidAccount, gatewayUnavailable
}

enum CampusAction: String {
    case inspect, loginSSO, loginDrcom, chooseUser, chooseGateway, confirmGateway
}

/// Runs in WebKit's isolated client world. Arguments are never interpolated into
/// the source. No field, page text, URL, ticket or service identifier is returned.
enum CampusDOM {
    static let script = #"""
        "use strict";
        const first = "http://10.30.45.4", second = "http://10.9.1.3", sso = "https://sso.tec.suda.edu.cn";
        const url = new URL(location.href);
        const {origin, pathname} = url;
        const all = (selector, root = document) => Array.from(root.querySelectorAll(selector));
        const visible = el => !!el && !el.closest('[hidden],[inert],[aria-hidden=true]') &&
            el.getClientRects().length > 0 && (!el.checkVisibility ||
            el.checkVisibility({checkOpacity:true,checkVisibilityCSS:true,opacityProperty:true,visibilityProperty:true}));
        const disabled = el => !!el.closest(':disabled,[aria-disabled=true],[inert]') || getComputedStyle(el).pointerEvents === 'none';
        const clean = value => (value || '').replace(/[\s\u200B\uFEFF]+/g, '');
        const label = el => clean(el.tagName === "INPUT" ? el.value : el.innerText);
        const buttons = 'button,input[type=button],input[type=submit],a,[role=button],.layui-layer-btn0,[onclick]';
        const clickables = (root, names) => {
          const options = all(buttons, root).filter(el => visible(el) && names.includes(label(el)));
          return options.filter(el => !options.some(child => child !== el && el.contains(child)));
        };
        if (window.top !== window || url.username || url.password ||
            ![first,second,sso,"http://10.9.1.3:801"].includes(origin)) return "blocked";
        if (!document.body || document.readyState === "loading") return "waiting";
        if (all('input[name=captchaCode],input[name=captcha],input[autocomplete=one-time-code],input[name=otp],.geetest_panel')
            .some(visible)) return "challenge";
        const errorText = all('[role=alert],.error,.error-msg,.message-error,#msg,#message,.boxy-inner,.layui-layer-content,.tip-box')
          .filter(visible).map(e => e.innerText || '').join(' ');
        if (/(需要验证码|请输入验证码|验证码错误|短信验证|二次验证|请完成验证)/.test(errorText)) return "challenge";
        // The capacity dialog also contains "下线" buttons. It must take
        // precedence over the generic already-online page classifier.
        const full = all(".layui-layer .layui-layer-title")
            .some(el => visible(el) && label(el) === "账号已超出最大登录数");
        if (full || /(?:账号已超出最大登录数|用户数超过限制|登录超过人数限制|(?:在线设备|在线终端|同时在线)(?:数量|数)?已达上限)/.test(clean(errorText)))
            return "deviceLimit";
        const logout = ["注销","注销页","下线","退出登录","强制下线"];
        if (logout.includes(clean(document.title)) ||
            all('button,h1,h2,a,input[type=button],[role=button]').some(el => visible(el) && logout.includes(label(el))))
            return "online";
        if (/(?:账号|帐号|用户名)或密码(?:不对|错误|不正确)|密码错误|密码不正确/.test(clean(errorText)))
            return "invalidAccount";
        if (/(?:系统繁忙|系统忙|认证超时|认证方法调用出现异常|内核接口不可用|网络错误|获取终端用户IP失败)/.test(clean(errorText)))
            return "gatewayUnavailable";
        if (afterDrcom && /(?:终端IP已经在线|登录成功)/.test(clean(errorText))) return "online";
        if (/(密码错误|账号或密码|用户名或密码|认证失败|登录失败|账户.*锁定|账号.*锁定|欠费|停机|密码不正确|无效用户|已达上限|强制下线)/.test(errorText))
            return "rejected";

        // A service must be unique by its *whole* visible name, and selected before
        // the separate confirm operation. Classes on an entire group never count.
        function gatewayService() {
          const name = "苏大网关";
          const allowedChoose = action === "chooseGateway";
          const allowedConfirm = action === "confirmGateway";
          const modal = '[role=dialog],.boxy-wrapper,.layui-layer,.tip-box,.modal,.ui-dialog,.ant-modal,.el-dialog';
          const candidates = [];
          const supports = (e, select, picked, disabledFlag = false) => {
            if (!candidates.some(c => c.el === e)) candidates.push({el:e, select, picked, disabledFlag});
          };
          for (const select of all("select").filter(visible)) {
            const items = [...select.options].filter(opt => clean(opt.label) === name && !opt.closest("[hidden]"));
            if (items.length > 1 || (items.length && select.multiple)) return "ambiguous";
            if (items.length === 1) {
              const opt = items[0];
              supports(select, () => {
                select.selectedIndex = opt.index;
                select.dispatchEvent(new Event("input", {bubbles:true}));
                select.dispatchEvent(new Event("change", {bubbles:true}));
              }, opt.selected, opt.matches(':disabled'));
            }
          }
          for (const radio of all('input[type=radio]')) {
            const labels = [...(radio.labels || [])].filter(el => visible(el) && label(el) === name);
            let next = radio.nextSibling;
            while (next && next.nodeType === 3 && !clean(next.nodeValue)) next = next.nextSibling;
            const sameText = next?.nodeType === 3 && clean(next.nodeValue) === name;
            const sameSpan = next?.nodeType === 1 && next.matches("span,b,strong") && visible(next) && label(next) === name;
            if (!labels.length && !(visible(radio) && (sameText || sameSpan))) continue;
            const hit = labels[0] || radio;
            supports(hit, () => hit.click(), radio.checked, radio.disabled);
          }
          const nodes = all('label,button,input[type=button],a,div,li,span,p,td,strong,b,h3,h4,[role=radio],[role=option]')
            .filter(el => visible(el) && !el.closest('select') && label(el) === name);
          for (const leaf of nodes.filter(el => !nodes.some(o => o !== el && el.contains(o)))) {
            if (candidates.some(c => c.el.contains(leaf) || leaf.contains(c.el) ||
              (c.el.tagName === 'INPUT' && c.el.nextElementSibling === leaf))) continue;
            let card = leaf;
            while (card.parentElement && card.parentElement !== document.body &&
              label(card.parentElement) === name && !card.parentElement.matches(modal)) card = card.parentElement;
            if (candidates.some(c => card.contains(c.el))) continue;
            const radios = all('input[type=radio]', card);
            if (radios.length > 1) return "ambiguous";
            const hit = leaf.closest('[role=radio],[role=option],button,label,a,[onclick]') || leaf;
            if (label(hit) !== name || hit.matches('a[href]:not([href^="#"]):not([href^="javascript:"])')) return "ambiguous";
            const chain = [card,...all('*',card)].filter(visible);
            const semantic = chain.filter(el => el.matches('[aria-checked],[aria-selected],[aria-pressed]'));
            const picked = radios.length ? radios[0].checked : semantic.length ?
              semantic.some(el => el.matches('[aria-checked=true],[aria-selected=true],[aria-pressed=true]')) :
              chain.some(el => el.matches('[data-selected=true],[data-checked=true],[data-state=checked],.anticon-check-circle,[data-icon=check-circle],.el-icon-success') ||
                [...el.classList].some(cls => /^(?:(?:is|item|service|card|service[-_]?item|option|radio|checked|select)[-_])?(active|selected|checked|chosen|current|isSelected|isChecked)$/i.test(cls)));
            supports(card, () => (radios[0] || hit).click(), picked, disabled(hit) || !!radios[0]?.disabled);
          }
          if (!candidates.length) return "waiting";
          if (candidates.length !== 1 || candidates[0].disabledFlag || disabled(candidates[0].el)) return "ambiguous";
          const item = candidates[0];
          const scope = item.el.closest(modal) || document;
          if (!item.picked) {
            if (allowedConfirm) return "ambiguous";
            if (allowedChoose) { item.select(); return "chosen"; }
            return "gateway";
          }
          // Reject conflicting choices even when a malformed widget claims two are selected.
          const others = ["移动用户","电信用户","联通用户"];
          if (all('[aria-checked=true],[aria-selected=true],[aria-pressed=true],.active,.selected,.checked',scope)
              .some(e => visible(e) && others.includes(label(e)))) return "ambiguous";
          const ok = clickables(scope, ["确认","确定"]);
          if (ok.length > 1) return "ambiguous";
          if (!ok.length || disabled(ok[0])) return "waiting";
          if (allowedConfirm) {
            if (ok[0].matches('a[href]:not([href^="#"]):not([href^="javascript:"])')) return "blocked";
            ok[0].click();
            return "confirmed";
          }
          return "gatewayReady";
        }

        // The observed Angular service page renders two .service-box divs. Its
        // selected model drives both active-bg and the conditional check-circle.
        function schoolGateway(root) {
          const boxes = all('.service-box', root).filter(visible);
          const choices = boxes.filter(box => {
            const names = all('.service', box).filter(visible);
            return names.length === 1 && label(names[0]) === "苏大网关";
          });
          if (!boxes.length) return "waiting";
          if (choices.length !== 1 || disabled(choices[0])) return "ambiguous";
          const target = choices[0];
          const marked = boxes.filter(box => box.classList.contains("active-bg"));
          const checked = boxes.filter(box => all('i[nztype="check-circle"],i.anticon-check-circle,[data-icon="check-circle"]', box)
            .some(icon => icon.getClientRects().length && (!icon.checkVisibility ||
              icon.checkVisibility({checkOpacity:true,checkVisibilityCSS:true}))));
          if (marked.length > 1 || checked.length > 1) return "ambiguous";
          if (marked[0] !== target) {
            if (action === "confirmGateway") return "ambiguous";
            if (action === "chooseGateway") { target.click(); return "chosen"; }
            return "gateway";
          }
          if (checked[0] !== target) return "waiting";
          const ok = all("button.button-6", root).filter(button => visible(button) && ["确定","确认"].includes(label(button)));
          if (ok.length > 1) return "ambiguous";
          if (!ok.length || disabled(ok[0]) || ok[0].classList.contains("ant-btn-loading")) return "waiting";
          if (action === "confirmGateway") { ok[0].click(); return "confirmed"; }
          return "gatewayReady";
        }

        if (origin === first) {
          if (/^\/portal\/entry\/pc\/guestAuthenticate(?:;|$)/.test(pathname)) {
            const frames = all('app-pc-guest-authenticate iframe').filter(visible);
            if (frames.length > 1) return "ambiguous";
            const doc = frames[0]?.contentDocument;
            if (!doc || doc.location.href === "about:blank" || doc.readyState === "loading") return "waiting";
            if (doc.location.origin !== first || doc.location.pathname !== "/cas-sso/login") return "blocked";
            const options = all("useless-visitor-switcher button.visitor-swticher",doc)
              .filter(el => visible(el) && label(el) === "我是用户");
            if (!options.length) return "waiting";
            const option = options[0];
            if (options.length !== 1 || option.form || option.hasAttribute("formaction") ||
                option.disabled || option.closest('[aria-disabled=true]')) return "ambiguous";
            if (action === "chooseUser") { option.click(); return "chosen"; }
            return "guest";
          }
          if (/^\/portal\/entry\/pc\/finish(?:;|$)/.test(pathname)) return "finish";
          if (/^\/portal\/entry\/pc\/serviceSelection(?:;[^/]*)?$/.test(pathname))
            return document.querySelector("app-service-selection") ?
              schoolGateway(document.querySelector("app-service-selection")) : gatewayService();
          if (all('input[type=password]').some(visible)) return "blocked";
          return "waiting";
        }
        // Dr.COM is a one-click login. After submission only inspect the
        // result (including the capacity dialog above) and verify connectivity.
        if (afterDrcom) return "waiting";
        const isSSO = origin === sso && pathname === "/login";
        const isDrcom = origin === second && pathname === "/" && clean(document.title) === "上网登录页";
        if (!isSSO && !isDrcom) return "waiting";
        if (isSSO && document.readyState !== "complete") return "waiting";
        if (isDrcom && !allowHTTP) return "blocked";
        // Never change providers or submit an explicitly selected carrier.
        if (isDrcom && all("select[name=ISP_select],div[name=ISP_radio] input:checked").some(e =>
            visible(e) && /移动|联通|电信/.test(e.tagName === "SELECT" ?
              e.selectedOptions[0]?.label || "" : e.closest("label")?.innerText || ""))) return "ambiguous";
        const users = all(isSSO ? 'input[name=username]' : 'input[name=DDDDD][type=text]').filter(visible);
        const passwords = all(isSSO ? 'input[name=password][type=password]' : 'input[name=upass][type=password]').filter(visible);
        if (users.length > 1 || passwords.length > 1) return "ambiguous";
        if (users.length !== 1 || passwords.length !== 1) return "waiting";
        const user = users[0], pass = passwords[0], form = user.form;
        if (!form || form !== pass.form || user.readOnly || pass.readOnly || disabled(user) || disabled(pass)) return "blocked";
        const target = new URL(form.action, location.href);
        if (target.username || target.password || target.origin !== origin ||
            (isSSO && (target.pathname !== "/login" || form.method.toLowerCase() !== "post"))) return "blocked";
        const login = clickables(document, ["登录","登錄","统一身份认证登录","校园网登录"]);
        if (login.length > 1) return "ambiguous";
        if (!login.length || disabled(login[0])) return "waiting";
        const button = login[0];
        if ((button.form && button.form !== form) || button.hasAttribute("formaction") || button.hasAttribute("formtarget") ||
            button.hasAttribute("formmethod") || button.matches('a[href]:not([href^="#"]):not([href^="javascript:"])'))
            return "blocked";
        if (isDrcom) {
          if (!gatewayReady || document.readyState !== "complete") return "waiting";
          if (form.name !== "f1" || button.form !== form || button.name !== "0MKKey" ||
              !/^\s*(?:return\s+)?ee\(1\)\s*;?\s*$/.test(button.getAttribute("onclick") || "")) return "blocked";
        }
        if (action !== (isSSO ? "loginSSO" : "loginDrcom")) return isSSO ? "sso" : "drcom";
        if (!username || !password || (user.maxLength > 0 && username.length > user.maxLength) ||
            (pass.maxLength > 0 && password.length > pass.maxLength)) return "blocked";
        function enter(el, value) {
          Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(el, value);
          for (const type of ["input","change","blur"]) el.dispatchEvent(new Event(type, {bubbles:true}));
        }
        enter(user, username);
        enter(pass, password);
        if (!button.isConnected || !visible(button) || disabled(button) || form.action !== target.href ||
            user.value !== username || pass.value !== password || location.href !== url.href) return "blocked";
        button.click();
        return "submitted";
        """#
}
