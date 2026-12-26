import AppKit
import SwiftUI
import ToolboxKit

/// History is local to the main window. It stores destinations only, never editable settings.
struct ToolboxRoute: Hashable {
    let page: Destination
    var activity = ""
    var metric: DashboardMetric?
    var trace: DashboardTrace = .all
}

struct SettingsFocus: Equatable {
    let section: String
    let nonce = UUID()
}

private struct FocusKey: EnvironmentKey {
    static let defaultValue: SettingsFocus? = nil
}

extension EnvironmentValues {
    var settingsFocus: SettingsFocus? {
        get { self[FocusKey.self] }
        set { self[FocusKey.self] = newValue }
    }
}

struct SettingsMatch: Identifiable, Equatable {
    let page: Destination
    let title: String
    let section: String?
    let hint: String?
    var id: Destination { page }
}

extension Host {
    func title(for destination: Destination) -> String {
        switch destination {
        case .dashboard: "仪表盘"
        case .activity: "活动记录"
        case .settings: "设置"
        case .tool(let id): registry.module(id)?.descriptor.name ?? Self.name
        }
    }

    var currentRoute: ToolboxRoute {
        route(for: destination)
    }

    func route(for page: Destination) -> ToolboxRoute {
        var item = ToolboxRoute(page: page, activity: page == .activity ? activitySource : "")
        if page == .dashboard && inspecting {
            item.metric = dashboard.metric
            item.trace = dashboard.trace
        }
        return item
    }

    func remember(_ item: ToolboxRoute) {
        past.append(item)
        if past.count > 40 { past.removeFirst(past.count - 40) }
        future.removeAll(keepingCapacity: true)
    }

    func inspect(_ metric: DashboardMetric, trace: DashboardTrace = .all, bringForward: Bool = false) {
        if destination != .dashboard { destination = .dashboard }
        if !inspecting { remember(currentRoute) }
        // A search target is a one-shot request. Replaying a previous scroll or detail
        // expansion as the user returns to the plots can move a button mid-click.
        settingsFocus = nil
        dashboard.select(metric, trace: trace)
        inspecting = true
        if bringForward { show(.dashboard) }
    }

    func showOverview() {
        guard destination == .dashboard else {
            destination = .dashboard
            return
        }
        if inspecting {
            if past.last == ToolboxRoute(page: .dashboard) {
                goBack()
            } else {
                remember(currentRoute)
                inspecting = false
            }
        }
    }

    func goBack() {
        guard let target = past.popLast() else { return }
        future.append(currentRoute)
        restoreNavigation(target)
    }

    func goForward() {
        guard let target = future.popLast() else { return }
        past.append(currentRoute)
        restoreNavigation(target)
    }

    private func restoreNavigation(_ target: ToolboxRoute) {
        browsingHistory = true
        defer { browsingHistory = false }
        settingsFocus = nil
        destination = target.page
        activitySource = target.activity
        inspecting = target.page == .dashboard && target.metric != nil
        if let metric = target.metric { dashboard.select(metric, trace: target.trace) }
    }

    /// Search only fixed setting names and registered tool descriptors.
    /// Avoid querying the network, journal, user credentials or process names.
    var matches: [SettingsMatch] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let pages: [Destination] =
            [.dashboard] + arrangedTools.map { .tool($0.descriptor.id) } + [.activity, .settings]
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        func includes(_ text: String) -> Bool {
            terms.allSatisfy { text.localizedStandardContains($0) }
        }
        var main = [SettingsMatch]()
        var other = [SettingsMatch]()
        for page in pages {
            let title = title(for: page)
            if includes(title) {
                main.append(SettingsMatch(page: page, title: title, section: nil, hint: nil))
            } else if let match = Self.topics[page]?.first(where: {
                includes(title + " " + $0.caption + " " + $0.keywords)
            }) {
                other.append(SettingsMatch(page: page, title: title, section: match.anchor, hint: match.caption))
            }
        }
        return main + other
    }

    func follow(_ match: SettingsMatch) {
        if match.page == .dashboard {
            if let section = match.section,
                let metric = DashboardMetric.allCases.first(where: { $0.searchAnchor == section })
            {
                inspect(metric)
            } else {
                showOverview()
            }
        } else {
            destination = match.page
        }
        searchText = ""
        settingsFocus = SettingsFocus(section: match.section ?? "top")
    }

    private typealias Topic = (caption: String, keywords: String, anchor: String?)
    private static let topics: [Destination: [Topic]] = [
        .dashboard: [
            ("系统监控", "电脑 状态 独立 桌面 最大化 趋势 曲线", nil),
            ("进程排行", "进程名 隐藏 排序 资源占用 隐私", "board.processes"),
            ("CPU 使用率", "核心 负载 处理器", DashboardMetric.cpu.searchAnchor),
            ("GPU 使用率", "显卡 图形 渲染器 分块", DashboardMetric.gpu.searchAnchor),
            ("内存使用", "交换空间 压力 RAM 锁定 压缩", DashboardMetric.memory.searchAnchor),
            ("磁盘空间", "读写 启动盘 硬盘 容量 可用 SSD", DashboardMetric.disk.searchAnchor),
            ("网络流量", "网速 接口 下载 上传 速率", DashboardMetric.network.searchAnchor),
            ("电源、显示与连接", "热状态 电池 电池循环 循环次数 分辨率 刷新率 工具状态", "board.status"),
        ],
        .tool("scenes"): [
            ("MC 服务器", "Minecraft 电源 睡眠 常驻 防睡眠 有线 情景 供电", nil),
            ("断电保护", "缓冲 屏幕 自动熄屏", "scene.policy"),
            ("电池与通知", "通知 充电 上限 电池", "scene.battery"),
            ("运行状态", "温度 温控 内存 局域网 IP 网线 资源 监控 性能 低电量", "scene.status"),
            ("高级设置与恢复", "备份 恢复 电源策略 还原", "scene.recovery"),
        ],
        .tool("resources"): [
            ("资源监测", "系统 监控 占用 提醒 通知 活动监视器 异常 记录", nil),
            ("预警条件", "内存 磁盘 交换空间 进程 阈值 增长 规则", "watch.rules"),
            ("重点服务", "趋势 进程 服务 缺测", "watch.services"),
        ],
        .tool("awake"): [
            ("屏幕常亮", "倒计时 自定义 时长 时间 定时 熄屏 睡眠", nil),
            ("合盖熄屏", "合盖 笔记本 接电", "awake.auto"),
            ("UU 虚拟显示器", "远程 远控 主屏 虚拟屏 被控", "awake.auto"),
            ("UU 显示规则", "镜像 内建屏幕 虚拟屏 分辨率 4K HiDPI", "awake.displayProfile"),
        ],
        .tool("clipboard"): [
            ("同步状态", "Unic 暂停 手动 传输 同步 剪切板 粘贴板", nil),
            ("远控规则", "UU 远程 被控 主控 方向 恢复 延迟 自动 切换", "clip.rules"),
            ("同步通道", "设备 检查 间隔 通道 频率", "clip.channel"),
        ],
        .tool("campus"): [
            ("校园账号", "认证 密码 登录 钥匙串 SDTEC CMCC Wi-Fi HTTP 权限 定位", nil),
            ("连接选项", "连接时 设备 下线 清空 提示 认证窗口", "campus.behavior"),
        ],
        .tool("network"): [
            ("首选线路", "网络连接 网卡 优先 顺序 Wi-Fi 以太网 有线 手机 USB iPhone 热点 路由 恢复", "net.order"),
            ("快捷授权", "权限 管理员 选路 服务", "net.order"),
            ("诊断结果", "网页 代理 出口 连通性 校园网 测试 DNS", "net.report"),
        ],
        .activity: [("本地历史", "日志 消息 历史 清空", nil)],
        .settings: [
            ("外观与通用", "深色 浅色 主题 颜色 启动 登录 动效 动画", nil),
            ("隐藏仪表盘进程名", "隐私 名称 共享 录屏 进程排行", "settings.monitor"),
            ("菜单栏与排列", "自定义 分组 显示 隐藏 排序 侧栏 固定 工具", "settings.order"),
            ("关于工具箱", "版本 退出", "settings.about"),
        ],
    ]
}

extension DashboardMetric {
    var searchAnchor: String { "metric." + rawValue }
}

extension Destination {
    var key: String {
        switch self {
        case .dashboard: "dashboard"
        case .settings: "settings"
        case .activity: "activity"
        case .tool(let id): id
        }
    }

    var icon: String {
        switch key {
        case "dashboard": "waveform.path.ecg"
        case "scenes": "moon"
        case "resources": "bell"
        case "awake": "display"
        case "clipboard": "doc.on.clipboard"
        case "campus": "graduationcap"
        case "network": "wifi"
        case "activity": "clock.arrow.circlepath"
        case "settings": "gearshape"
        default: "square.grid.2x2.fill"
        }
    }
}

/// The system sidebar uses an unboxed symbol. Colour marks selection or an issue.
struct PaneIcon: View {
    let page: Destination
    var size: CGFloat = 21
    var fallback: String? = nil
    var selected = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        Image(systemName: page.icon == "square.grid.2x2.fill" ? fallback ?? page.icon : page.icon)
            .font(.system(size: min(17, size * 0.74), weight: selected ? .semibold : .regular))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(selected ? Color.accentColor : p.ink.opacity(p.dark ? 0.78 : 0.69))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
