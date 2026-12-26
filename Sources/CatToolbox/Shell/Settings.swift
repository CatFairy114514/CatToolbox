import ServiceManagement
import SwiftUI
import ToolboxKit

struct SettingsPane: View {
    let host: Host
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    private var p: Palette { Palette(scheme) }
    var body: some View {
        SettingsBody {
            VStack(spacing: 11) {
                AppearancePicker(host: host)
                ToolSections([
                    ToolSection("settings.general", "通用", targets: ["settings.monitor"]),
                    ToolSection("settings.order", "菜单栏与排列"),
                    ToolSection("settings.about", "关于"),
                ]) { section in
                    switch section {
                    case "settings.general":
                        SettingsGroup(title: "") {
                            SettingLine(title: "登录时自动启动", note: host.login.hint) {
                                if host.login.needsApproval {
                                    Button("查看登录项") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(
                                        .link)
                                } else {
                                    SwitchView(
                                        label: "登录时自动启动",
                                        binding: Binding(get: { host.login.enabled }, set: host.setLogin),
                                        mini: true)
                                }
                            }
                            SettingDivider()
                            SettingLine(
                                title: "界面动效", note: reduceMotion ? "已遵循系统的「减弱动态效果」设置。" : nil,
                                height: 42
                            ) {
                                SwitchView(
                                    label: "界面动效",
                                    binding: Binding(get: { host.preferences.animate }, set: host.setAnimate),
                                    mini: true)
                            }.help("同时遵循系统的「减弱动态效果」设置")
                            SettingDivider()
                            SettingLine(title: "在仪表盘隐藏进程名称", note: "资源预警的记录单独管理。") {
                                SwitchView(
                                    label: "隐藏进程名称",
                                    binding: Binding(
                                        get: { host.dashboard.hideProcessNames }, set: host.setProcessPrivacy)
                                )
                                .testLocation("settings.privacy")
                            }
                        }.id("settings.monitor")
                    case "settings.order":
                        quickModules.id("settings.order")
                    default:
                        SettingsGroup(title: "") {
                            HStack(spacing: 10) {
                                BrandGlyph(size: 34)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(Host.name).font(.body.weight(.medium))
                                    Text("版本 \(host.version) · 关窗后仍在菜单栏运行").font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 6)
                                ToolActionButton(title: "退出工具箱") { host.shouldQuit() }
                                    .help("退出时将尝试恢复由工具箱暂停的同步")
                            }.padding(ToolMetrics.rowInset)
                        }.id("settings.about")
                    }
                }
            }
            if host.settingsFailed { Text("当前偏好暂时无法保存。").foregroundStyle(p.warning) }
        }.onAppear { host.login.refresh() }
    }
    private var quickModules: some View {
        let groups = host.toolGroups()
        let modules = groups.flatMap(\.tools)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                ToolSectionTitle(title: "显示在菜单栏")
                Spacer(minLength: 6)
                Text("已显示 \(host.registry.quickModules.count) / \(modules.count)")
                    .font(.system(size: 12, design: .rounded))
                    .monospacedDigit().foregroundStyle(p.secondary)
                    .contentTransition(.numericText())
                    .animation(motion ? Motion.quick : nil, value: host.registry.quickModules.count)
            }.padding(.horizontal, 4)
            VStack(spacing: 0) {
                SettingLine(title: "工具排列") {
                    SlidingPicker(
                        label: "工具排列", options: ToolArrangement.allCases,
                        selection: Binding(get: { host.arrangement }, set: host.setArrangement),
                        width: 148, name: { $0.title })
                }
                SettingDivider()
                ForEach(Array(modules.enumerated()), id: \.element.descriptor.id) { index, module in
                    let id = module.descriptor.id
                    VStack(spacing: 0) {
                        if index != 0 { SettingDivider() }
                        HStack(spacing: 10) {
                            Text(module.descriptor.name).singleLine()
                            Spacer(minLength: 0)
                            HStack(spacing: 3) {
                                if host.arrangement == .custom && modules.count > 1 {
                                    SymbolButton(
                                        symbol: "chevron.up", title: "上移 \(module.descriptor.name)", size: 26,
                                        fontSize: 12
                                    ) {
                                        shift(id, by: -1)
                                    }.disabled(index == 0)
                                    SymbolButton(
                                        symbol: "chevron.down", title: "下移 \(module.descriptor.name)", size: 26,
                                        fontSize: 12
                                    ) {
                                        shift(id, by: 1)
                                    }.disabled(index == modules.count - 1)
                                    Spacer().frame(width: 8)
                                }
                                SwitchView(
                                    label: "在菜单栏显示\(module.descriptor.name)",
                                    binding: Binding(
                                        get: { host.registry.layout.visible.contains(id) },
                                        set: { host.togglePin(id, value: $0) }), mini: true
                                )
                                .testLocation("pin." + id)
                            }
                        }.padding(.horizontal, ToolMetrics.rowInset).frame(minHeight: 42)
                    }
                }
            }.tile()
            Text(
                host.arrangement == .custom
                    ? "在侧栏长按拖动，或使用上方箭头排序。隐藏工具后，后台任务仍会运行。" : "开关只控制菜单栏显示。切换为自定义，可以恢复原有排序。"
            )
            .font(.system(size: 12)).foregroundStyle(p.secondary)
            .fixedSize(horizontal: false, vertical: true).padding(.leading, 4)
        }
    }
    private func shift(_ id: String, by direction: Int) {
        withAnimation(motion ? Motion.focus : nil) {
            host.shiftTool(id, by: direction)
        }
    }
}

struct ActivityPane: View {
    let host: Host
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    @LocalState private var confirmClear = false
    private var filter: String { host.activitySource }
    private var p: Palette { Palette(scheme) }
    var body: some View {
        let items = host.journal.items.filter { filter.isEmpty || $0.source == filter }
        let calendar = Calendar.autoupdatingCurrent
        let groups = Dictionary(grouping: items, by: { calendar.startOfDay(for: $0.time) })
        let days = groups.keys.sorted(by: >)
        SettingsBody {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(items.count) 条记录")
                        .font(.system(size: 30, weight: .semibold)).monospacedDigit()
                        .contentTransition(.numericText()).accessibilityAddTraits(.isHeader)
                    Text("仅保留最近 150 条，不记录剪贴板内容。")
                        .foregroundStyle(.secondary).font(.system(size: 12)).fixedSize(
                            horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                ActionMenu(
                    title: filter.isEmpty ? "全部工具" : (host.registry.module(filter)?.descriptor.name ?? "工具箱"),
                    symbol: "line.3.horizontal.decrease", small: false, glass: true, maxLabelWidth: 122
                ) {
                    Button("全部工具") { host.activitySource = "" }
                    Divider()
                    Button("工具箱") { host.activitySource = "host" }
                    ForEach(host.arrangedTools, id: \.descriptor.id) { module in
                        Button(module.descriptor.name) { host.activitySource = module.descriptor.id }
                    }
                }
                SymbolButton(symbol: "trash", title: "清空活动记录", size: 32, fontSize: 13.5) { confirmClear = true }
                    .liquid(Circle()).disabled(host.journal.items.isEmpty)
            }.padding(.vertical, 18).padding(.horizontal, 4)
            if host.journal.writeFailed {
                Text("记录暂时只在内存中，未能保存到磁盘。").font(.callout).foregroundStyle(p.warning)
            }
            if items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 28)).foregroundStyle(
                        .secondary
                    ).accessibilityHidden(true)
                    Text("暂无记录").font(.system(size: 15, weight: .medium))
                    Text("工具的状态变化会显示在这里。")
                        .font(.system(size: 12.5)).foregroundStyle(p.secondary)
                }.frame(maxWidth: .infinity, minHeight: 238)
            } else {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(days, id: \.self) { day in
                        let dayItems = groups[day] ?? []
                        VStack(alignment: .leading, spacing: 10) {
                            ToolSectionTitle(title: dayLabel(day, calendar: calendar))
                                .padding(.leading, 4)
                            LazyVStack(spacing: 0) {
                                ForEach(dayItems) { item in
                                    VStack(spacing: 0) {
                                        if item.id != dayItems.first?.id {
                                            Hairline().padding(.leading, 48).padding(
                                                .trailing, ToolMetrics.rowInset)
                                        }
                                        row(item)
                                    }
                                }
                            }.tile()
                        }
                    }
                }
            }
        }
        .animation(motion ? Motion.focus : nil, value: filter)
        .alert("清空全部活动记录？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { host.journal.clear() }
        } message: {
            Text("只清空工具箱的本地记录，Unic 的剪贴板历史会保留。")
        }
    }
    private func dayLabel(_ date: Date, calendar: Calendar) -> String {
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        return date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh-Hans-CN")))
    }
    private func row(_ item: Activity) -> some View {
        let tint = item.kind == .warning ? p.warning : p.secondary
        return HStack(spacing: 12) {
            Image(systemName: symbol(item.kind)).font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 19, height: 23)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.message).font(.body).fixedSize(
                    horizontal: false, vertical: true)
                Text(host.registry.module(item.source)?.descriptor.name ?? item.title).font(.system(size: 11.75))
                    .foregroundStyle(p.secondary)
            }
            Spacer(minLength: 6)
            Text(
                item.time,
                format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
            )
            .font(.system(size: 12, design: .rounded)).monospacedDigit()
            .foregroundStyle(p.secondary).fixedSize()
        }.padding(.horizontal, ToolMetrics.rowInset).padding(.vertical, 12)
    }
    private func symbol(_ kind: Activity.Kind) -> String {
        switch kind {
        case .info: "info.circle"
        case .warning: "exclamationmark.triangle"
        case .resumed: "play.fill"
        case .paused: "pause.fill"
        case .setting: "slider.horizontal.3"
        }
    }
}
