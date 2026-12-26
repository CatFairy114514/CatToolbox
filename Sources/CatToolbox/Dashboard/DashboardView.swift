import SwiftUI
import ToolboxKit

extension DashboardMetric {
    func color(_ p: Palette) -> Color {
        switch self {
        case .network: Color(rgb: p.dark ? 0x58c6ff : 0x007edc)
        case .gpu: Color(rgb: p.dark ? 0xb99bff : 0x8652e7)
        case .cpu: Color(rgb: p.dark ? 0x67aeff : 0x167bea)
        case .memory: Color(rgb: p.dark ? 0x39d3b4 : 0x009e83)
        case .disk: Color(rgb: p.dark ? 0xffb15a : 0xe8841f)
        }
    }
    func highlight(_ p: Palette) -> Color {
        switch self {
        case .network, .cpu: Color(rgb: p.dark ? 0x57d3fa : 0x4bbbef)
        case .gpu: Color(rgb: p.dark ? 0xecabff : 0xbd8bf5)
        case .memory: Color(rgb: p.dark ? 0x7eeac7 : 0x46cfb4)
        case .disk: Color(rgb: p.dark ? 0xffd697 : 0xf19a34)
        }
    }
}

struct DashboardView: View {
    let host: Host
    let size: CGSize
    let monitor: Bool
    @LocalState private var cursor: BoardPointer?
    @LocalState private var details = false
    @Environment(\.catMotion) private var motion
    @Environment(\.contentVisible) private var visible
    private var inspecting: Bool { !monitor && host.inspecting }
    var body: some View {
        let layout = BoardLayout(size: size, monitor: monitor)
        let compact = !layout.rail && !layout.stacked && !inspecting
        VStack(spacing: layout.gap) {
            BoardToolbar(host: host, layout: layout, monitor: monitor, inspecting: inspecting, cursor: $cursor)
                .frame(width: layout.width, height: layout.heading)
                .padding(.top, layout.top)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    ZStack(alignment: .topLeading) {
                        if inspecting {
                            DashboardTrend(
                                host: host, compact: layout.width < 600,
                                plotHeight: layout.detailHeight(in: size), headerRange: layout.width >= 670
                            )
                            .compositingGroup()
                            .transition(motion ? Motion.pane : .identity)
                        } else {
                            VStack(spacing: layout.gap) {
                                board(layout)
                                if details && compact {
                                    inspector(layout, .detail).padding(.bottom, layout.bottom).id("board.more")
                                }
                            }.compositingGroup().transition(motion ? Motion.pane : .identity)
                        }
                    }
                    .animation(motion ? Motion.page : nil, value: inspecting)
                    .frame(width: layout.width)
                    .padding(.bottom, details && compact ? 0 : layout.bottom)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .testLocation("dashboard.content")
                    .id("top")
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: inspecting) { proxy.scrollTo("top", anchor: .top) }
                .task(id: monitor ? nil : host.settingsFocus) {
                    guard !monitor, !inspecting, let request = host.settingsFocus else { return }
                    await Task.yield()
                    guard !Task.isCancelled, host.settingsFocus == request else { return }
                    if request.section == "board.status" && compact {
                        details = true
                        await Task.yield()
                        guard !Task.isCancelled, host.settingsFocus == request else { return }
                        proxy.scrollTo("board.more", anchor: .bottom)
                    } else {
                        proxy.scrollTo(request.section, anchor: .top)
                    }
                }
                .onChange(of: details) { _, expanded in
                    if compact {
                        withAnimation(motion ? Motion.quick : nil) {
                            if expanded {
                                proxy.scrollTo("board.more", anchor: .bottom)
                            } else {
                                proxy.scrollTo("board.status", anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: host.dashboard.paused) { cursor = nil }
        .onChange(of: host.dashboard.range) { cursor = nil }
        .onChange(of: inspecting) { cursor = nil }
        .onChange(of: compact) { details = false }
        .onChange(of: visible) { cursor = nil }
        .onChange(of: size) { cursor = nil }
    }

    @ViewBuilder private func board(_ layout: BoardLayout) -> some View {
        if layout.rail {
            HStack(alignment: .top, spacing: layout.gap) {
                VStack(spacing: layout.gap) {
                    metrics(layout)
                    HStack(spacing: layout.gap) {
                        VStack(spacing: 0) {
                            card(.network, layout)
                            BoardDivider(vertical: false)
                            card(.disk, layout)
                        }
                        .frame(width: layout.transferWidth, height: layout.processSize.height)
                        .modifier(BoardSheet(radius: layout.radius, embedded: layout.embedded))
                        processes(layout)
                    }
                }
                status(layout)
            }
        } else if layout.joined {
            HStack(spacing: 0) {
                card(.cpu, layout)
                BoardDivider(vertical: true)
                VStack(spacing: 0) {
                    card(.gpu, layout)
                    BoardDivider(vertical: false)
                    card(.memory, layout)
                    BoardDivider(vertical: false)
                    card(.network, layout)
                    BoardDivider(vertical: false)
                    card(.disk, layout)
                }
            }
            .frame(height: layout.overviewHeight)
            .tile(20)
            if layout.stacked {
                processes(layout).tile(12)
                status(layout).tile(12)
            } else {
                HStack(alignment: .top, spacing: 0) {
                    processes(layout)
                    BoardDivider(vertical: true).frame(width: layout.gap, height: layout.processSize.height)
                    status(layout)
                }.tile(20)
            }
        } else {
            metrics(layout)
            transfers(layout).modifier(BoardSheet(radius: layout.radius, embedded: layout.embedded))
            if layout.stacked {
                processes(layout)
                status(layout)
            } else {
                HStack(alignment: .top, spacing: layout.gap) {
                    processes(layout)
                    status(layout)
                }
            }
        }
        if host.arrangedTools.count > 6 {
            inspector(layout, .additional)
        }
    }

    private func transfers(_ layout: BoardLayout) -> some View {
        HStack(spacing: 0) {
            card(.network, layout)
            BoardDivider(vertical: true)
            card(.disk, layout)
        }
        .frame(height: layout.transferHeight)
    }

    private func metrics(_ layout: BoardLayout) -> some View {
        HStack(spacing: 0) {
            card(.cpu, layout)
            BoardDivider(vertical: true)
            card(.gpu, layout)
            BoardDivider(vertical: true)
            card(.memory, layout)
        }
        .frame(height: layout.primaryHeight)
        .modifier(BoardSheet(radius: layout.radius, embedded: layout.embedded, grouped: layout.joined))
    }

    private func inspector(_ layout: BoardLayout, _ section: BoardStatus.Section = .summary) -> BoardStatus {
        BoardStatus(host: host, layout: layout, monitor: monitor, details: $details, section: section)
    }

    private func status(_ layout: BoardLayout) -> some View {
        inspector(layout)
            .testLocation("dashboard.status").id("board.status")
    }

    private func card(_ metric: DashboardMetric, _ layout: BoardLayout) -> some View {
        let size = layout.size(for: metric)
        return MonitorMetric(host: host, metric: metric, layout: layout, monitor: monitor, cursor: $cursor)
            .frame(width: size.width, height: size.height)
            .testLocation("card." + metric.rawValue)
    }

    private func processes(_ layout: BoardLayout) -> some View {
        ProcessTable(host: host, layout: layout)
            .frame(width: layout.processSize.width, height: layout.processSize.height)
            .modifier(BoardSheet(radius: layout.radius, embedded: layout.embedded, grouped: layout.joined))
            .testLocation("dashboard.processes").id("board.processes")
    }
}

private struct BoardToolbar: View {
    let host: Host
    let layout: BoardLayout
    let monitor: Bool
    let inspecting: Bool
    @Binding var cursor: BoardPointer?
    private var model: DashboardModel { host.dashboard }
    @Environment(\.colorScheme) private var scheme
    private var p: Palette { Palette(scheme) }

    var body: some View {
        let compact = layout.width < 580
        let large = layout.width >= 890
        HStack(spacing: compact ? 6 : 10) {
            if inspecting {
                Button(action: host.showOverview) {
                    Label("系统概览", systemImage: "square.grid.2x2")
                        .font(.system(size: 13, weight: .medium)).fixedSize()
                        .padding(.horizontal, 10).frame(height: 30)
                }.buttonStyle(Touchable(radius: 15, resting: p.chip)).testLocation("board.overview")
            } else {
                machineTitle(compact: compact)
            }
            Spacer(minLength: 0)
            if inspecting || (large && !layout.rail) { state(showTime: layout.width >= 920) }
            if large {
                SlidingPicker(
                    label: "显示时段", options: DashboardRange.allCases,
                    selection: Binding(get: { model.range }, set: { model.range = $0 }),
                    width: 204, name: { "\($0.rawValue / 60) 分钟" }
                )
                .help("所有曲线使用同一时段").testLocation("board.range")
            } else if !inspecting || layout.width >= 670 {
                ActionMenu(title: model.range.title, small: true, maxLabelWidth: monitor ? 74 : 106) { ranges }
            }
            ActionMenu(title: "每 \(model.interval.rawValue) 秒", small: true, maxLabelWidth: monitor ? 70 : 87) {
                Picker("刷新间隔", selection: Binding(get: { model.interval }, set: model.setInterval)) {
                    ForEach(DashboardInterval.allCases, id: \.self) { option in
                        Text("每 \(option.rawValue) 秒").tag(option)
                    }
                }.pickerStyle(.inline)
            }.accessibilityLabel("刷新间隔，每 \(model.interval.rawValue) 秒")
            Button(action: model.togglePause) {
                Image(systemName: model.paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 12)).foregroundStyle(model.paused ? p.accent : p.ink)
                    .frame(width: 30, height: 30).contentShape(.circle)
            }.buttonStyle(Touchable(radius: 15, resting: model.paused ? p.softBlue : monitor ? p.chip : .clear))
                .testLocation("board.pause")
                .accessibilityLabel(model.paused ? "继续采样" : "暂停采样")
                .help(model.paused ? "继续刷新" : "暂停后悬停曲线可对照同一时刻，后台工具照常运行")
            let zoomed = host.monitorFillsDesktop || host.monitorFullScreen
            let title = monitor ? (host.monitorFullScreen ? "退出全屏" : zoomed ? "还原大小" : "铺满桌面") : "独立窗口"
            Button(action: monitor ? host.resizeMonitor : host.openMonitor) {
                HStack(spacing: 6) {
                    Image(
                        systemName: monitor
                            ? (zoomed
                                ? "arrow.down.forward.and.arrow.up.backward"
                                : "arrow.up.backward.and.arrow.down.forward") : "macwindow.on.rectangle"
                    )
                    .font(.system(size: 13, weight: .medium))
                    if !compact && (!inspecting || layout.width >= 740) {
                        Text(title).font(.system(size: 12.5, weight: .medium))
                    }
                }.padding(.horizontal, compact ? 9 : 11).frame(height: 30)
                    .contentShape(.capsule)
            }
            .buttonStyle(Touchable(radius: 15, resting: .clear))
            .liquid(Capsule())
            .accessibilityLabel(title).help(monitor ? title : "打开独立监控窗口  ⌘3")
            .testLocation("board.window")
        }.environment(\.inSettings, !monitor)
    }

    private var ranges: some View {
        Picker("显示时段", selection: Binding(get: { model.range }, set: { model.range = $0 })) {
            ForEach(DashboardRange.allCases, id: \.self) { value in Text(value.title).tag(value) }
        }.pickerStyle(.inline)
    }

    private func state(showTime: Bool) -> some View {
        let paused = model.paused
        let live = model.displayedPoint != nil
        let color = paused ? p.warning : model.preview || !live ? p.secondary : DashboardMetric.memory.color(p)
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            if model.preview && paused && layout.width >= 1090 { Text("模拟数据").foregroundStyle(p.secondary) }
            let compare = !inspecting && paused && cursor != nil
            let hint = !inspecting && paused && showTime && layout.width >= 905 && live
            Text(
                compare
                    ? "对照" : paused ? (hint ? "已暂停 · 悬停对照" : "已暂停") : model.preview ? "模拟数据" : live ? "实时" : "读取中"
            )
            if compare, let cursor {
                Text(DashboardValue.clock(cursor.date)).monospacedDigit()
            } else if showTime, let point = model.displayedPoint {
                Text(DashboardValue.clock(point.date)).monospacedDigit().foregroundStyle(p.secondary)
            }
        }.font(.system(size: 12)).foregroundStyle(color).fixedSize()
    }

    private func machineTitle(compact: Bool) -> some View {
        let machine = model.machine?.hardware ?? MachineHardware.current
        let time = model.displayedPoint.map { "已运行 " + DashboardValue.uptime($0.uptime) }
        return HStack(spacing: layout.rail ? 15 : 11) {
            if layout.rail {
                Text("系统概览").font(.system(size: !monitor ? 19 : layout.expanded ? 30 : 25, weight: .semibold))
                    .tracking(-0.6)
                state(showTime: true)
            } else {
                if monitor && !compact {
                    DevicePortrait(product: machine.product, battery: model.machine?.power?.percent != nil)
                        .frame(width: layout.heading * 1.38)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        let name = machine.product?.components(separatedBy: " (").first
                        Text(layout.width >= 890 ? machine.title : compact ? machine.chip : name ?? machine.chip)
                            .font(.system(size: compact ? 16 : 19, weight: .semibold))
                            .tracking(-0.35).singleLine().help(machine.product ?? machine.chip)
                        if layout.width < 890 { state(showTime: false) }
                    }
                    Text(
                        [layout.width >= 890 ? machine.system : compact ? nil : machine.chip, time].compactMap {
                            $0
                        }.joined(separator: "  ·  ")
                    )
                    .font(.system(size: 12)).foregroundStyle(p.secondary)
                    .singleLine().minimumScaleFactor(0.84)
                    .help(machine.system + " · 运行时间不含睡眠。图表只保留在本机内存中。")
                }
            }
        }
    }
}
