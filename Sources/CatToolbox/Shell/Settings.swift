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
        ToolPage(title: "设置") {
            Text("版本 \(host.version)")
                .font(.system(size: 12, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(p.secondary)
        } content: {
            AppearancePicker(host: host)
            SettingsGroup(title: "通用") {
                SettingLine(symbol: "power", title: "登录时自动启动", note: host.login.hint, height: 49) {
                    if host.login.needsApproval {
                        Button("查看登录项") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.link)
                    } else {
                        SwitchView(
                            label: "登录时自动启动", binding: Binding(get: { host.login.enabled }, set: host.setLogin),
                            mini: true)
                    }
                }
                SettingDivider()
                SettingLine(
                    symbol: "waveform.path", title: "界面动效", note: reduceMotion ? "已遵循系统的「减弱动态效果」设置。" : nil,
                    height: 49
                ) {
                    SwitchView(
                        label: "界面动效", binding: Binding(get: { host.preferences.animate }, set: host.setAnimate),
                        mini: true)
                }.help("同时遵循系统的「减弱动态效果」设置")
            }
            quickModules
            if host.settingsFailed { Text("当前偏好暂时无法保存。").foregroundStyle(p.warning) }
            Hairline().padding(.top, 2)
            HStack(spacing: 10) {
                Image(systemName: "menubar.rectangle").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(p.secondary).accessibilityHidden(true)
                Text("关闭窗口后，工具箱仍在菜单栏运行。")
                    .foregroundStyle(p.secondary).font(.system(size: 12.5))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                ToolActionButton(title: "退出工具箱") { host.shouldQuit() }
                    .help("退出时将尝试恢复由工具箱暂停的同步")
            }.padding(.horizontal, 4)
        }.onAppear { host.login.refresh() }
    }
    private var quickModules: some View {
        let modules = host.registry.orderedModules
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                ToolSectionTitle(title: "菜单栏快捷工具")
                Spacer(minLength: 6)
                Text("已显示 \(host.registry.quickModules.count) / \(modules.count)")
                    .font(.system(size: 12, design: .rounded))
                    .monospacedDigit().foregroundStyle(p.secondary)
                    .contentTransition(.numericText())
                    .animation(motion ? Motion.quick : nil, value: host.registry.quickModules.count)
            }.padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(modules.enumerated()), id: \.element.descriptor.id) { index, module in
                    let id = module.descriptor.id
                    VStack(spacing: 0) {
                        if index != 0 { SettingDivider() }
                        SettingLine(
                            symbol: module.descriptor.symbol, title: module.descriptor.name, height: 52,
                            symbolAccent: host.registry.layout.visible.contains(id)
                        ) {
                            HStack(spacing: 3) {
                                if modules.count > 1 {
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
                                        set: { host.togglePin(id, value: $0) }), mini: true)
                            }
                        }
                    }
                }
            }.tile()
            Text(modules.count > 1 ? "使用上下箭头排序。隐藏工具后，后台任务仍会运行。" : "隐藏工具后，后台任务仍会运行。")
                .font(.system(size: 12)).foregroundStyle(p.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, 4)
        }
    }
    private func shift(_ id: String, by direction: Int) {
        withAnimation(motion ? Motion.focus : nil) {
            host.registry.move(id, by: direction)
        }
    }
}

struct ActivityPane: View {
    let host: Host
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    @LocalState private var confirmClear = false
    @LocalState private var filter = ""
    private var p: Palette { Palette(scheme) }
    var body: some View {
        let items = host.journal.items.filter { filter.isEmpty || $0.source == filter }
        let calendar = Calendar.autoupdatingCurrent
        let groups = Dictionary(grouping: items, by: { calendar.startOfDay(for: $0.time) })
        let days = groups.keys.sorted(by: >)
        ToolPage(title: "活动记录", subtitle: "仅在本机保留最近 150 条，不记录剪贴板内容。") {
            ToolActionGroup {
                ActionMenu(
                    title: filter.isEmpty ? "全部工具" : (host.registry.module(filter)?.descriptor.name ?? "工具箱"),
                    symbol: "line.3.horizontal.decrease", small: false, glass: true, maxLabelWidth: 122
                ) {
                    Button("全部工具") { filter = "" }
                    Divider()
                    Button("工具箱") { filter = "host" }
                    ForEach(host.registry.modules, id: \.descriptor.id) { module in
                        Button(module.descriptor.name) { filter = module.descriptor.id }
                    }
                }
                SymbolButton(symbol: "trash", title: "清空活动记录", size: 32, fontSize: 13.5) { confirmClear = true }
                    .liquid(Circle()).disabled(host.journal.items.isEmpty)
            }
        } content: {
            if host.journal.writeFailed {
                Text("记录暂时只在内存中，未能保存到磁盘。").font(.callout).foregroundStyle(p.warning)
            }
            if items.isEmpty {
                VStack(spacing: 12) {
                    ToolStatusIcon(symbol: "clock.arrow.circlepath", tint: p.accent, size: 56)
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
                                        if item.id != dayItems.first?.id { Hairline().padding(.leading, 60) }
                                        row(item)
                                    }
                                }
                            }.tile()
                        }
                    }
                }
            }
        }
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
        let tint = item.kind == .warning ? p.warning : item.kind == .info ? p.secondary : p.accent
        return HStack(spacing: 12) {
            Image(systemName: symbol(item.kind)).font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 31, height: 31).background(tint.opacity(0.115), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.message).font(.system(size: 13.5, weight: .medium)).fixedSize(
                    horizontal: false, vertical: true)
                Text(item.title).font(.system(size: 11.75)).foregroundStyle(p.secondary)
            }
            Spacer(minLength: 6)
            Text(
                item.time,
                format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
            )
            .font(.system(size: 12, design: .rounded)).monospacedDigit()
            .foregroundStyle(p.secondary).fixedSize()
        }.padding(.horizontal, 17).padding(.vertical, 13)
    }
    private func symbol(_ kind: Activity.Kind) -> String {
        switch kind {
        case .info: "info"
        case .warning: "exclamationmark.triangle"
        case .resumed: "play.fill"
        case .paused: "pause.fill"
        case .setting: "slider.horizontal.3"
        }
    }
}
