import AppKit
import SwiftUI
import ToolboxKit

struct BrandGlyph: View {
    var size: CGFloat = 32
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: size * 0.278, style: .continuous)
        CatLogo(size: size * 0.69)
            .foregroundStyle(Color.white)
            .frame(width: size, height: size)
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color(rgb: dark ? 0x474c5c : 0x393e4d), Color(rgb: 0x10121a),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .overlay(shape.strokeBorder(.white.opacity(dark ? 0.23 : 0.10), lineWidth: 0.75))
                .shadow(color: Color.black.opacity(0.16), radius: 2.5, y: 1.5)
            }.accessibilityHidden(true)
    }
}

extension Destination {
    fileprivate var trackKey: String {
        if case .tool(let id) = self { return "tool." + id }
        return key
    }
}

private struct SidebarItem: View {
    let host: Host
    let destination: Destination
    let title: String
    let symbol: String
    var status: ToolSummary?
    var grip = false
    var rowHeight = SidebarLift.rowHeight
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var animate
    var body: some View {
        let p = Palette(scheme)
        let selected = host.destination == destination
        Button {
            if destination == .dashboard {
                host.showOverview()
            } else if !selected {
                host.destination = destination
            }
        } label: {
            HStack(spacing: 10) {
                PaneIcon(page: destination, size: 21, fallback: symbol, selected: selected)
                Text(title).font(.system(size: 13.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(p.ink)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 1)
                if grip {
                    Image(systemName: "line.3.horizontal").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? p.accent : p.secondary).accessibilityHidden(true)
                } else if let status, status.health == .needsAttention || status.health == .paused {
                    Image(
                        systemName: status.health == .paused ? "pause.circle.fill" : "exclamationmark.circle.fill"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(p.tone(status.health)).help(status.label)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: rowHeight)
            .contentShape(.rect(cornerRadius: 11))
        }
        .buttonStyle(Touchable(radius: 11, scale: 0.992))
        .trackTarget(destination.trackKey)
        .testLocation("sidebar." + destination.key)
        .help(status.map { title + " · " + $0.label } ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(animate ? Motion.selection : nil, value: selected)
    }
}

private struct SidebarTools: View {
    let host: Host
    let rowHeight: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(scheme)
        VStack(alignment: .leading, spacing: 9) {
            if host.arrangement == .custom {
                CustomToolList(host: host)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: rowHeight - 22) {
                            ForEach(host.toolGroups()) { group in
                                VStack(alignment: .leading, spacing: rowHeight < 35 ? 1 : 2) {
                                    Text(group.title).font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(p.secondary).padding(.horizontal, 12).padding(.bottom, 2)
                                        .accessibilityAddTraits(.isHeader)
                                    ForEach(group.tools, id: \.descriptor.id) { tool in
                                        let d = tool.descriptor
                                        SidebarItem(
                                            host: host, destination: .tool(d.id), title: d.name,
                                            symbol: d.symbol, status: tool.summary,
                                            rowHeight: rowHeight
                                        )
                                        .id(d.id)
                                        #if DEBUG
                                            .onGeometryChange(for: CGRect.self) {
                                                $0.frame(in: .scrollView(axis: .vertical))
                                            } action: { rect in
                                                if host.preview { host.fixtureSidebarFrames[d.id] = rect }
                                            }
                                        #endif
                                    }
                                }
                            }
                        }
                    }
                    .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                    .modifier(OverflowEdges())
                    #if DEBUG
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: { height in
                            if host.preview { host.fixtureSidebarHeight = height }
                        }
                    #endif
                    .onChange(of: host.destination, initial: true) { _, next in
                        if case .tool(let id) = next { proxy.scrollTo(id) }
                    }
                }
            }
        }
    }
}

private struct CustomToolList: View {
    let host: Host
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var animate
    @LocalState private var lift: SidebarLift?
    @LocalState private var hover: Int?
    @LocalState private var viewport = CGRect.zero
    @LocalState private var position = ScrollPosition(idType: String.self)
    private var p: Palette { Palette(scheme) }

    var body: some View {
        let modules = host.registry.orderedModules
        VStack(alignment: .leading, spacing: 8) {
            Text(lift == nil ? "长按拖动排序" : lift?.canDrop == false ? "松开取消" : "松开保存")
                .font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 12)
                .foregroundStyle(lift == nil ? p.secondary : lift?.canDrop == false ? p.warning : p.accent)
            ScrollView(.vertical) {
                VStack(spacing: SidebarLift.spacing) {
                    ForEach(Array(modules.enumerated()), id: \.element.descriptor.id) { i, module in
                        row(module, index: i).id(module.descriptor.id)
                    }
                }
                .scrollTargetLayout()
                .background(alignment: .top) {
                    if let lift {
                        Capsule().strokeBorder(
                            p.accent.opacity(0.56), style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                        )
                        .background(p.softBlue, in: .capsule)
                        .frame(height: SidebarLift.rowHeight)
                        .offset(y: CGFloat(lift.target) * SidebarLift.stride)
                    }
                }
                .overlay {
                    SidebarPointer(
                        order: host.registry.layout.order, viewport: viewport,
                        changed: { lift = $0 }, select: { host.destination = .tool($0) },
                        commit: host.commitSidebarMove,
                        scroll: { position.scrollTo(y: $0) }
                    )
                    .accessibilityHidden(true)
                }
                .onContinuousHover { phase in
                    if case .active(let point) = phase {
                        hover = SidebarLift.index(at: point.y, count: modules.count)
                    } else {
                        hover = nil
                    }
                }
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self) {
                $0.visibleRect
            } action: { _, rect in
                viewport = rect
            }
            .onChange(of: host.destination, initial: true) { _, next in
                if case .tool(let id) = next { position.scrollTo(id: id) }
            }
        }
    }

    private func row(_ module: any ToolboxModule, index: Int) -> some View {
        let d = module.descriptor
        let held = lift?.source == index
        return SidebarItem(
            host: host, destination: .tool(d.id), title: d.name, symbol: d.symbol,
            status: module.summary, grip: held || (lift == nil && index == hover)
        )
        .background {
            if held {
                Capsule().fill(p.chrome).overlay(Capsule().strokeBorder(p.accent.opacity(0.55), lineWidth: 1))
                    .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
            }
        }
        .offset(y: lift?.offset(for: index) ?? 0)
        .opacity(held && lift?.canDrop == false ? 0.55 : 1)
        .zIndex(held ? 1 : 0)
        .animation(animate && !held && lift != nil ? Motion.quick : nil, value: lift?.target)
        .accessibilityHint("长按后上下拖动排序，按 Escape 取消")
        .accessibilityAction(named: "上移") { host.shiftTool(d.id, by: -1) }
        .accessibilityAction(named: "下移") { host.shiftTool(d.id, by: 1) }
    }
}

/// The system supplies a full-height glass sidebar and reserves the titlebar as safe area.
/// No overlay, material or custom-drawn traffic light is needed in its content.
struct Sidebar: View {
    let host: Host
    @FocusState private var focused: Bool
    @LocalState private var groupedRowHeight = SidebarLift.rowHeight
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        CatSurface(host: host, visible: host.windowVisible) {
            let rowHeight = host.arrangement == .categories ? groupedRowHeight : SidebarLift.rowHeight
            let compact = rowHeight < SidebarLift.rowHeight
            VStack(alignment: .leading, spacing: 0) {
                searchBar.padding(.horizontal, 2).padding(.top, 6).padding(.bottom, compact ? 8 : 14)
                if host.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    SidebarItem(
                        host: host, destination: .dashboard, title: "仪表盘",
                        symbol: "waveform.path.ecg", rowHeight: rowHeight
                    ).padding(.bottom, compact ? 5 : 15)
                    SidebarTools(host: host, rowHeight: rowHeight).trackTarget("viewport")
                    Spacer(minLength: 8)
                    Hairline().padding(.horizontal, 10).padding(.bottom, compact ? 4 : 7)
                    SidebarItem(
                        host: host, destination: .activity, title: "活动记录",
                        symbol: "clock.arrow.circlepath", rowHeight: rowHeight)
                    SidebarItem(
                        host: host, destination: .settings, title: "设置", symbol: "gearshape",
                        rowHeight: rowHeight)
                    HStack {
                        ToolArrangementPicker(host: host, compact: true)
                        Spacer(minLength: 4)
                        ScreenOffButton(host: host, height: 30).disabled(host.previewingSystem).testLocation(
                            "sidebar.off")
                    }.padding(.horizontal, 8).padding(.top, compact ? 4 : 9)
                } else {
                    searchResults
                }
            }
            .padding(.horizontal, 11).padding(.bottom, compact ? 10 : 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .trackSelection(host.destination.trackKey, style: .sidebar)
            // Grow the nine navigation rows and the gaps between groups as space
            // becomes available. Dragging in custom order always uses its own geometry.
            .onGeometryChange(for: CGFloat.self) { area in
                min(SidebarLift.rowHeight, max(31, 31 + floor((area.size.height - 460) / 18)))
            } action: {
                groupedRowHeight = $0
            }
        }
        .onChange(of: host.searchRequests) { _, _ in focused = true }
        .onChange(of: host.destination) { _, _ in focused = false }
    }

    private var searchBar: some View {
        let p = Palette(scheme)
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("搜索", text: Binding(get: { host.searchText }, set: { host.searchText = $0 }))
                .textFieldStyle(.plain).focused($focused).focusEffectDisabled()
                .foregroundStyle(p.ink)
                .onSubmit { if let match = host.matches.first { choose(match) } }
                .onExitCommand {
                    host.searchText = ""
                    focused = false
                }
                .accessibilityLabel("搜索工具和设置")
            if !host.searchText.isEmpty {
                Button {
                    host.searchText = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }.buttonStyle(.plain).accessibilityLabel("清除搜索")
            }
        }.font(.system(size: 13)).foregroundStyle(p.secondary)
            .padding(.horizontal, 10).frame(height: 31)
            .background(p.chip, in: .capsule)
            .overlay(Capsule().strokeBorder(p.border, lineWidth: 0.7))
            .contentShape(.capsule).onTapGesture { focused = true }
            .testLocation("sidebar.search")
    }

    private func choose(_ item: SettingsMatch) {
        focused = false
        host.follow(item)
    }

    private var searchResults: some View {
        let matches = host.matches
        return ScrollView {
            if matches.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.title2)
                    Text("未找到相关设置")
                }.foregroundStyle(.secondary).padding(.top, 38)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(matches) { item in
                        Button {
                            choose(item)
                        } label: {
                            HStack(spacing: 10) {
                                PaneIcon(page: item.page)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).font(.body).singleLine()
                                    if let hint = item.hint {
                                        Text(hint).font(.caption).foregroundStyle(.secondary).singleLine()
                                    }
                                }
                            }.padding(9).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }.buttonStyle(Touchable(radius: 10)).testLocation("result." + item.page.key)
                    }
                }
            }
        }.scrollBounceBehavior(.basedOnSize)
    }
}

struct WindowWash: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Color(rgb: scheme == .dark ? 0x1d1d1f : 0xf5f5f7).allowsHitTesting(false)
    }
}

struct ToolboxWindow: View {
    let host: Host
    @LocalState private var state = WindowAtmosphere()
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.catStaticPreview) private var still
    private var animate: Bool { host.motionEnabled(visible: host.windowVisible, reduce: reduce, still: still) }
    var body: some View {
        CatSurface(host: host, visible: host.windowVisible) {
            GeometryReader { area in
                ZStack(alignment: .top) {
                    DestinationPage(host: host, destination: host.destination, size: area.size)
                        .id(host.destination)
                        .transition(animate ? Motion.pane : .identity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .animation(animate ? Motion.page : nil, value: host.destination)
                .clipped()
            }
            .environment(\.atmosphere, state)
            .background {
                WindowBackdrop(destination: host.destination, state: state).ignoresSafeArea()
            }
            .onChange(of: host.destination) { _, _ in
                state.scroll = 0
                state.response = 0
                state.pointer = 0
            }
        }
    }
}

/// Pin a departing view to the destination it was built for. Only the new page
/// may receive an action, a search request, or foreground refreshes.
private struct DestinationPage: View {
    let host: Host
    let destination: Destination
    let size: CGSize
    @Environment(\.atmosphere) private var atmosphere
    private var current: Bool { host.destination == destination }
    var body: some View {
        Group {
            if destination == .dashboard {
                DashboardView(host: host, size: size, monitor: false)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 0) {
                            Color.clear.frame(height: 0).id("top")
                            page.environment(\.inSettings, true)
                                .environment(
                                    \.paneWidth,
                                    min(
                                        ToolMetrics.detailWidth,
                                        size.width - 2 * ToolMetrics.detailInset(for: size.width)))
                        }
                        .frame(maxWidth: ToolMetrics.detailWidth, alignment: .topLeading)
                        .padding(.horizontal, ToolMetrics.detailInset(for: size.width))
                        .padding(.top, 14).padding(.bottom, 30)
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onScrollGeometryChange(for: CGFloat.self) { scroll in
                        min(320, max(0, scroll.contentOffset.y + scroll.contentInsets.top))
                    } action: { _, y in
                        if current { atmosphere?.scroll = y }
                    }
                    .environment(\.settingsFocus, current ? host.settingsFocus : nil)
                    .task(id: host.settingsFocus) {
                        guard current, let request = host.settingsFocus else { return }
                        await Task.yield()
                        guard current, host.settingsFocus == request && !Task.isCancelled else { return }
                        proxy.scrollTo(request.section, anchor: .top)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(current)
        .accessibilityHidden(!current)
        .environment(\.contentVisible, current && host.windowVisible)
        .transaction { transaction in
            if !current {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch destination {
        case .dashboard: EmptyView()
        case .settings: SettingsPane(host: host)
        case .activity: ActivityPane(host: host)
        case .tool(let id):
            if let module = host.registry.module(id) {
                VStack(alignment: .leading, spacing: 12) {
                    module.detailView()
                        .environment(\.readOnlySettings, host.previewingSystem && id == CampusTool.info.id)
                    ToolConnections(host: host, source: id)
                }
            }
        }
    }
}
