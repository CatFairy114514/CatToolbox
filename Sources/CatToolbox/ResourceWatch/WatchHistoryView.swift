import SwiftUI

struct WatchHistoryView: View {
    let tool: ResourceWatchTool
    @Environment(\.colorScheme) private var scheme
    @LocalState private var confirm = false
    private var p: Palette { Palette(scheme) }

    private var selection: UUID? {
        if case .detail(let id) = tool.page { return id }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if selection != nil {
                    Button {
                        tool.page = .history
                    } label: {
                        Image(systemName: "chevron.backward").font(.body.weight(.medium))
                            .frame(width: 24, height: 24)
                    }.buttonStyle(.bordered).help("返回预警记录")
                        .accessibilityLabel("返回预警记录").testLocation("history.back")
                } else {
                    PaneIcon(page: .tool("resources"), size: 29)
                }
                Text(selection == nil ? "预警记录" : "事件详情").font(.headline)
                if tool.preview { Text("模拟数据").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Button("完成") { tool.page = nil }.keyboardShortcut(.defaultAction).testLocation("history.done")
            }.padding(.horizontal, 20).frame(height: 56)
            Divider()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    if let selection {
                        if let event = tool.book.items.first(where: { $0.id == selection }) {
                            detail(event)
                        } else {
                            ContentUnavailableView(
                                "记录已失效", systemImage: "clock.badge.exclamationmark",
                                description: Text("这条记录已过期、被清除或未能保存。"))
                        }
                    } else {
                        list
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 16)
            }.id(selection).scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack {
                ToolActionButton(
                    title: "打开活动监视器", symbol: "arrow.up.right", compact: true, action: tool.openActivityMonitor
                ).disabled(tool.preview)
                Spacer()
                if selection == nil {
                    Button(tool.isEnabled ? "清除已结束记录…" : "清除预警记录…", role: .destructive) {
                        confirm = true
                    }.disabled(!tool.book.items.contains(where: { !tool.isEnabled || !$0.ongoing }))
                }
            }.padding(.horizontal, 20).frame(height: 50)
        }
        .frame(width: 550, height: 450).background(WindowWash())
        .environment(\.inSettings, true).environment(\.locale, Locale(identifier: "zh-Hans-CN"))
        .onExitCommand { tool.page = nil }
        .alert("清除本工具的记录？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive, action: tool.clearHistory)
        } message: {
            Text(tool.isEnabled ? "当前预警将保留。其他工具的记录不受影响。" : "将删除本工具的所有记录，包括待复核的事件。")
        }
    }

    @ViewBuilder private var list: some View {
        if tool.book.items.isEmpty {
            ContentUnavailableView(
                "暂无预警记录", systemImage: "clock.badge.checkmark",
                description: Text("发现异常后会在这里记录采样结果。")
            )
            .frame(minHeight: 198)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(tool.book.items) { event in
                    if event.id != tool.book.items.first?.id { SettingDivider() }
                    Button {
                        tool.page = .detail(event.id)
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: event.ongoing ? event.peak.symbol : "checkmark.circle.fill")
                                .font(.system(size: 17)).foregroundStyle(
                                    event.ongoing ? event.peak.color(p) : p.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(event.reasons).font(.body.weight(.medium)).lineLimit(2)
                                Text(date(event.opened)).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(status(event))
                                Text("最高" + event.peak.title).font(.callout).foregroundStyle(.secondary)
                            }.fixedSize()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(
                                .secondary)
                        }.padding(13).contentShape(.rect)
                    }.buttonStyle(Touchable(radius: 9)).testLocation("history." + event.id.uuidString)
                }
            }.tile()
        }
        SettingsNote("只保存在本机，最多保留 30 天、100 条，共 1 MB。")
    }

    private func status(_ event: WatchIncident) -> String {
        if !event.ongoing { return "已恢复" }
        if !tool.isEnabled || tool.stale || tool.point == nil { return "上次异常，当前未知" }
        if event.unknown { return event.level == .clear ? "上次异常，当前未知" : "部分待复核" }
        return "持续中"
    }

    private func date(_ value: Date) -> String { value.formatted(date: .abbreviated, time: .standard) }

    private func observedDuration(_ event: WatchIncident) -> String? {
        let elapsed = (event.ended ?? event.last).timeIntervalSince(event.opened)
        guard !event.hasGap, elapsed > 0, elapsed.isFinite else { return nil }
        if elapsed < 60 { return "不足 1 分钟" }
        let format = DateComponentsFormatter()
        format.allowedUnits = [.day, .hour, .minute]
        format.unitsStyle = .full
        format.maximumUnitCount = 2
        return format.string(from: elapsed)
    }

    @ViewBuilder private func detail(_ event: WatchIncident) -> some View {
        SettingsGroup(title: "") {
            HStack(spacing: 12) {
                Image(systemName: event.peak.symbol).font(.system(size: 20)).foregroundStyle(event.peak.color(p))
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.reasons).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(status(event) + " · 最高" + event.peak.title).foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                if let span = observedDuration(event) {
                    Text("已观测 " + span).font(.callout).foregroundStyle(.secondary).fixedSize()
                }
            }.padding(13)
            SettingDivider()
            fields {
                item("首次发现", date(event.opened))
                if let peakAt = event.peakAt { item("达到最高等级", date(peakAt)) }
                item(event.ongoing ? "最近采样" : "恢复时间", date(event.ended ?? event.last))
            }
            SettingDivider()
            HStack(spacing: 15) {
                measure("启动盘可用", WatchValue.disk(event.point.disk), "最低 " + WatchValue.disk(event.minimumDisk))
                Divider()
                measure(
                    "已用交换空间", WatchValue.reading(event.point.swap, for: .swap),
                    "最高 " + WatchValue.reading(event.maximumSwap, for: .swap))
            }.padding(13).fixedSize(horizontal: false, vertical: true)
        }
        if event.point.incomplete { SettingsNote(event.point.coverageLabel, warning: true) }
        if event.incomplete || event.hasGap {
            SettingsNote("部分读数缺失或采样中断，首次发现时间可能晚于实际越线时间。", warning: true)
        }
        ForEach(event.causes) { cause in
            causeDetails(cause)
        }
        SettingsNote("进程内存用量供排查参考，无法据此判断磁盘占用来源。")
    }

    private func fields<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 9, content: content).padding(13).font(.system(size: 12.5))
    }

    private func item(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }

    private func measure(_ name: String, _ value: String, _ bound: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name + " · 最近").font(.callout).foregroundStyle(.secondary)
            Text(value).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(bound).font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private func causeDetails(_ cause: WatchCause) -> some View {
        let state =
            cause.ended != nil
            ? "已解除"
            : cause.uncertain || !tool.isEnabled || tool.stale || tool.point == nil
                ? "待复核" : cause.level.title
        return SettingsGroup(title: cause.key.title) {
            fields {
                item("状态", state)
                if case .growth(let id) = cause.key {
                    item("进程", (cause.name ?? "名称未知") + " · PID \(id.pid)")
                    if let since = cause.trendStart {
                        item("趋势起点", date(since) + " · " + WatchValue.size(cause.baseline))
                    }
                    if let name = cause.name, ResourceReader.targets.contains(name) {
                        item("重点服务", "已计入同轮合计")
                    }
                }
                let first = WatchValue.reading(cause.firstValue, for: cause.key)
                item("首次发现", date(cause.first) + " · " + (cause.firstIsBound == true ? "至少 " : "") + first)
                let label = cause.key == .disk ? "最低" : "最高"
                let reading = (cause.worstIsBound ? "至少 " : "") + WatchValue.reading(cause.worst, for: cause.key)
                item(label, (cause.worstAt.map { date($0) + " · " } ?? "") + reading)
                let value = cause.value.map { WatchValue.reading($0, for: cause.key) } ?? "无读数"
                item("最近", cause.confirmedExit == true ? "已确认相关进程退出" : (cause.lowerBound ? "至少 " : "") + value)
                if let ended = cause.ended { item("解除时间", date(ended)) }
                if cause.gap { item("采样连续性", "期间有缺测") }
            }
            if let peakTargets = cause.targetsAtPeak {
                SettingDivider()
                MoreSettings(id: "watch.targets", title: "合计最高时的各进程占用") {
                    fields {
                        ForEach(peakTargets, id: \.name) { target in
                            let bound = target.readable < target.count ? "至少 " : ""
                            let total = target.readable > 0 ? bound + WatchValue.size(target.bytes) : "无可用读数"
                            item(target.name, total)
                        }
                    }
                }
            }
        }
    }
}
