import AppKit
import SwiftUI

/// The status item is the only anchor. The panel can't take focus, move the
/// user to a different desktop, intercept a click or become a Dock window.
@MainActor
final class CampusBanner {
    private weak var button: NSStatusBarButton?
    private weak var host: Host?
    private var panel: NSPanel?
    private var timer: Task<Void, Never>?
    private var generation: UInt = 0
    private var animate: Bool {
        guard host?.preferences.animate == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            let number = button?.window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                as? NSNumber
        else { return false }
        return CGDisplayIsAsleep(number.uint32Value) == 0
    }

    func attach(to button: NSStatusBarButton, host: Host) {
        self.button = button
        self.host = host
    }

    static func frame(anchor: CGRect, visible: CGRect) -> CGRect {
        let size = CampusBannerView.size
        let x = min(visible.maxX - size.width - 12, max(visible.minX + 12, anchor.midX - size.width / 2))
        let y = min(visible.maxY, anchor.minY) - size.height - 7
        return CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size)
    }

    func preview() {
        present(.working(.gateway), ssid: CampusLink.names[0], example: true)
        let token = generation
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1300))
            guard let self, self.generation == token else { return }
            self.present(.online, ssid: CampusLink.names[0], example: true)
        }
    }

    func present(_ status: CampusStatus, ssid: String, example: Bool = false) {
        guard CampusLink.names.contains(ssid), let host, !host.popoverVisible,
            let button, let window = button.window, let screen = window.screen
        else {
            dismiss()
            return
        }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let frame = Self.frame(anchor: anchor, visible: screen.visibleFrame)
        timer?.cancel()
        generation &+= 1
        let token = generation
        let view = CampusBannerView(status: status, ssid: ssid, motion: animate, example: example)
        let pane: NSPanel
        let entering = panel == nil
        if let panel {
            pane = panel
        } else {
            pane = NSPanel(
                contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            pane.isReleasedWhenClosed = false
            pane.hidesOnDeactivate = false
            pane.isFloatingPanel = true
            pane.level = .statusBar
            pane.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
            pane.ignoresMouseEvents = true
            pane.isOpaque = false
            pane.backgroundColor = .clear
            pane.hasShadow = true
            pane.animationBehavior = .none
            pane.isExcludedFromWindowsMenu = true
            panel = pane
        }
        pane.appearance = host.preferences.theme.appearance
        if let content = pane.contentView as? NSHostingView<CampusBannerView> {
            content.rootView = view
        } else {
            let content = NSHostingView(rootView: view)
            content.sizingOptions = []
            content.frame = CGRect(origin: .zero, size: frame.size)
            pane.contentView = content
        }
        let slide = entering && animate
        pane.setFrame(slide ? frame.offsetBy(dx: 0, dy: 11) : frame, display: true)
        pane.alphaValue = slide ? 0 : 1
        pane.orderFrontRegardless()
        if slide {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                pane.animator().alphaValue = 1
                pane.animator().setFrame(frame, display: true)
            }
        }
        // A stalled web process should not leave a permanent notification.
        let ms = status.busy ? 16000 : (status == .online ? 1850 : 3900)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(ms)) } catch { return }
            guard let self, self.generation == token, let pane = self.panel else { return }
            if self.animate {
                NSAnimationContext.runAnimationGroup(
                    { context in
                        context.duration = 0.23
                        context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                        pane.animator().alphaValue = 0
                        pane.animator().setFrame(pane.frame.offsetBy(dx: 0, dy: 12), display: true)
                    }, completionHandler: nil)
                // WindowServer can suspend animation completions while all
                // displays are asleep. Retire the panel on our own deadline.
                do { try await Task.sleep(for: .milliseconds(230)) } catch { return }
            }
            if self.generation == token { self.dismiss() }
        }
    }

    func dismiss() {
        generation &+= 1
        timer?.cancel()
        timer = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}

struct CampusBannerView: View {
    static let size = CGSize(width: 258, height: 68)
    let status: CampusStatus
    let ssid: String
    let motion: Bool
    var example = false
    @Environment(\.colorScheme) private var scheme

    private var detail: String {
        switch status {
        case .online: ssid + "  ·  已联网"
        case .otherRoute: "Mac 正在使用其他默认出口"
        case .problem(.routeUnavailable): "直连正常，系统网页访问失败"
        case .problem(.partialAccess): "直连正常，部分网站不可达"
        case .working(let step): step.label
        case .problem(.needsHTTP): "第二站需要 HTTP 授权"
        case .problem(.challenge): "请在浏览器完成验证"
        case .problem(.deviceLimit): "在线设备已达上限"
        case .problem(.boundDevices): "需要手动处理设备绑定"
        case .problem(.releaseFailed): "未能确认设备下线"
        case .problem(.rejected): "请检查校园账号或密码"
        case .problem(.ambiguous): "请手动确认校园服务"
        default: "打开工具箱查看详情"
        }
    }
    var body: some View {
        let p = Palette(scheme)
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        HStack(spacing: 13) {
            ZStack {
                Circle().fill(status.busy || status == .online ? p.softBlue : p.warning.opacity(0.11))
                if status == .online {
                    CampusCheckmark(motion: motion).foregroundStyle(p.accent)
                } else if status.busy {
                    Image(systemName: "wifi").font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .symbolEffect(.variableColor.iterative, options: .repeating, isActive: motion)
                } else {
                    Image(systemName: "exclamationmark").font(.system(size: 20, weight: .bold))
                        .foregroundStyle(p.warning)
                }
            }.frame(width: 41, height: 41).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(
                    status.busy
                        ? "正在连接校园网"
                        : (status == .online ? "校园网已连接" : status == .otherRoute ? "校园网直连正常" : "校园网需要处理")
                )
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(p.ink)
                Text(example ? "动画预览  ·  " + (status.busy ? "连接中" : "连接成功") : detail).font(.system(size: 12))
                    .foregroundStyle(p.secondary).singleLine()
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial, in: shape)
        .background(shape.fill(p.chrome.opacity(p.dark ? 0.90 : 0.83)))
        .overlay(shape.strokeBorder(p.border, lineWidth: 0.75))
        .animation(motion ? Motion.quick : nil, value: status)
        .accessibilityElement(children: .combine)
    }
}

private struct CampusCheckmark: View {
    let motion: Bool
    @LocalState private var drawn = false
    var body: some View {
        ZStack {
            Circle().stroke(lineWidth: 1.7)
                .scaleEffect(motion && !drawn ? 0.55 : 1.08)
                .opacity(motion && !drawn ? 0.65 : 0)
            Path { path in
                path.move(to: CGPoint(x: 3, y: 11))
                path.addLine(to: CGPoint(x: 9, y: 17))
                path.addLine(to: CGPoint(x: 20, y: 5))
            }
            .trim(from: 0, to: drawn || !motion ? 1 : 0)
            .stroke(style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
            .frame(width: 23, height: 23)
        }
        .onAppear {
            if motion { withAnimation(.spring(response: 0.47, dampingFraction: 0.74)) { drawn = true } }
        }
    }
}
