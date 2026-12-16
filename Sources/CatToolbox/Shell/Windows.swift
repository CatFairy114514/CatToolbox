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

private struct SidebarItem: View {
    let host: Host
    let destination: Destination
    let title: String
    let symbol: String
    var status: ToolSummary?
    let idSpace: Namespace.ID
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var animate
    var body: some View {
        let p = Palette(scheme)
        let selected = host.destination == destination
        Button {
            guard !selected else { return }
            host.destination = destination
        } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .symbolVariant(selected ? .fill : .none)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? p.accent : p.text)
                    .frame(width: 19)
                Text(title).font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? p.ink : p.text)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 1)
                if let status, status.health == .needsAttention || status.health == .paused {
                    Image(
                        systemName: status.health == .paused ? "pause.circle.fill" : "exclamationmark.circle.fill"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(p.tone(status.health)).help(status.label)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .contentShape(.capsule)
            .background {
                if selected {
                    Capsule()
                        .fill(p.accent.opacity(p.dark ? 0.16 : 0.105))
                        .matchedGeometryEffect(id: "selection", in: idSpace)
                }
            }
        }
        .buttonStyle(Touchable(radius: 19, scale: 0.986))
        .help(status.map { title + " · " + $0.label } ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(animate ? Motion.spring : nil, value: selected)
    }
}

/// The system supplies a full-height glass sidebar and reserves the titlebar as safe area.
/// No overlay, material or custom-drawn traffic light is needed in its content.
struct Sidebar: View {
    let host: Host
    @Namespace private var tools
    @Namespace private var navigation
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        CatSurface(host: host, visible: host.windowVisible) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    BrandGlyph(size: 34)
                    Text(Host.name)
                        .font(.system(size: 16.5, weight: .semibold, design: .rounded))
                        .singleLine().tracking(-0.35).minimumScaleFactor(0.90)
                }
                .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 28)
                Text("工具")
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(p.secondary)
                    .padding(.leading, 13).padding(.bottom, 8)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(spacing: 3) {
                            ForEach(host.registry.orderedModules, id: \.descriptor.id) { item in
                                let d = item.descriptor
                                SidebarItem(
                                    host: host, destination: .tool(d.id), title: d.name, symbol: d.symbol,
                                    status: item.summary, idSpace: tools
                                )
                                .id(d.id)
                            }
                        }
                    }
                    .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                    .onChange(of: host.destination, initial: true) { _, next in
                        if case .tool(let id) = next { proxy.scrollTo(id) }
                    }
                }
                Spacer(minLength: 14)
                Hairline().padding(.horizontal, 11).padding(.bottom, 11)
                VStack(spacing: 3) {
                    SidebarItem(
                        host: host, destination: .activity, title: "活动记录",
                        symbol: "clock.arrow.circlepath", idSpace: navigation)
                    SidebarItem(
                        host: host, destination: .settings, title: "设置", symbol: "gearshape", idSpace: navigation)
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct WindowWash: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        let p = Palette(scheme)
        ZStack {
            p.window
            if !solid {
                LinearGradient(
                    colors: [p.blue.opacity(p.dark ? 0.070 : 0.064), .clear, Color.indigo.opacity(0.025)],
                    startPoint: .top, endPoint: .bottom)
                EllipticalGradient(
                    colors: [p.blue.opacity(p.dark ? 0.24 : 0.15), .clear],
                    center: UnitPoint(x: 0.025, y: 0.05), startRadiusFraction: 0, endRadiusFraction: 0.49)
                EllipticalGradient(
                    colors: [Color(rgb: 0x8589e9).opacity(p.dark ? 0.10 : 0.07), .clear],
                    center: UnitPoint(x: 0.96, y: 0.04), startRadiusFraction: 0, endRadiusFraction: 0.52)
            }
        }.allowsHitTesting(false)
    }
}

struct ToolboxWindow: View {
    let host: Host
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.catStaticPreview) private var still
    var body: some View {
        let animate = host.preferences.animate && !reduce && !still && host.windowVisible
        CatSurface(host: host, visible: host.windowVisible) {
            GeometryReader { area in
                let inset = ToolMetrics.detailInset(for: area.size.width)
                ZStack(alignment: .top) {
                    ScrollView(.vertical) {
                        page
                            .frame(maxWidth: ToolMetrics.detailWidth, alignment: .topLeading)
                            .padding(.horizontal, inset)
                            .padding(.top, 10).padding(.bottom, 28)
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .id(host.destination)
                    .transition(
                        animate
                            ? .asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 5)).animation(Motion.page),
                                removal: .opacity.animation(Motion.outgoing)) : .identity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()
                .animation(animate ? Motion.quick : nil, value: host.destination)
            }
            .background { WindowWash().ignoresSafeArea() }
        }
    }
    @ViewBuilder private var page: some View {
        switch host.destination {
        case .settings: SettingsPane(host: host)
        case .activity: ActivityPane(host: host)
        case .tool(let id):
            if let module = host.registry.module(id) { module.detailView() }
        }
    }
}

private struct ToolSurface: View {
    let tool: any ToolboxModule
    var body: some View { tool.quickView() }
}

private struct ScrollShadows: OptionSet {
    let rawValue: Int
    static let above = Self(rawValue: 1)
    static let below = Self(rawValue: 2)
    init(rawValue: Int) { self.rawValue = rawValue }
    init(_ geometry: ScrollGeometry) {
        var directions: Self = []
        if geometry.visibleRect.minY > 1 { directions.insert(.above) }
        if geometry.visibleRect.maxY + 1 < geometry.contentSize.height { directions.insert(.below) }
        self = directions
    }
}

/// Only the cards scroll. The header and footer remain operable on small displays.
struct QuickPanel: View {
    let host: Host
    let availableHeight: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    private var p: Palette { Palette(scheme) }
    @LocalState private var edges: ScrollShadows = []
    var body: some View {
        let viewport = ToolMetrics.quickViewport(available: availableHeight)
        CatSurface(host: host, visible: host.popoverVisible) {
            VStack(spacing: 0) {
                header
                ViewThatFits(in: .vertical) {
                    cards.fixedSize(horizontal: false, vertical: true)
                    ScrollView(.vertical) {
                        cards.padding(.vertical, 2)
                    }
                    .scrollIndicators(.automatic)
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: viewport)
                    .onScrollGeometryChange(for: ScrollShadows.self) { geometry in
                        ScrollShadows(geometry)
                    } action: { _, changed in
                        edges = changed
                    }
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(
                                colors: [edges.contains(.above) ? .clear : .white, .white],
                                startPoint: .top, endPoint: .bottom
                            ).frame(height: 20)
                            Color.white
                            LinearGradient(
                                colors: [.white, edges.contains(.below) ? .clear : .white],
                                startPoint: .top, endPoint: .bottom
                            ).frame(height: 22)
                        }
                    }
                }
                .frame(maxHeight: viewport)
                .fixedSize(horizontal: false, vertical: true)
                footer
            }
            .padding(.horizontal, ToolMetrics.quickInset)
            .frame(width: ToolMetrics.quickWidth)
            .background {
                ZStack {
                    p.window.opacity(solid ? 1 : (p.dark ? 0.50 : 0.55))
                    if !solid {
                        EllipticalGradient(
                            colors: [p.blue.opacity(p.dark ? 0.10 : 0.065), .clear],
                            center: .topLeading, startRadiusFraction: 0, endRadiusFraction: 0.72)
                    }
                }.ignoresSafeArea().allowsHitTesting(false)
            }
        }
    }
    private var header: some View {
        HStack(spacing: 9) {
            BrandGlyph(size: 28)
            Text(Host.name)
                .font(.system(size: 15, weight: .semibold, design: .rounded)).tracking(-0.3)
            Spacer()
            SymbolButton(symbol: "gearshape", title: "设置", size: 30, fontSize: 15) { host.show(.settings) }
                .liquid(Circle())
        }.padding(.leading, 5).padding(.trailing, 3)
            .frame(height: ToolMetrics.quickHeader)
    }
    private var footer: some View {
        HStack(spacing: 5) {
            ToolActionButton(title: "打开工具箱", symbol: "arrow.up.right.square", compact: false) {
                host.show(nil)
            }
            Spacer()
            SymbolButton(symbol: "clock.arrow.circlepath", title: "活动记录", size: 31, fontSize: 14.5) {
                host.show(.activity)
            }
            SymbolButton(symbol: "power", title: "退出 Cat的工具箱", size: 31, fontSize: 14.5) {
                host.shouldQuit()
            }
        }.padding(.horizontal, 3).frame(height: ToolMetrics.quickFooter)
    }

    @ViewBuilder private var cards: some View {
        let modules = host.registry.quickModules
        if modules.isEmpty {
            VStack(spacing: 11) {
                Image(systemName: "pin.slash").font(.system(size: 20, weight: .regular)).foregroundStyle(
                    p.secondary)
                Text("未固定任何工具").font(.system(size: 14, weight: .medium))
                ToolActionButton(title: "管理快捷工具", highlighted: true, compact: true) { host.show(.settings) }
            }.frame(maxWidth: .infinity, minHeight: 132).tile()
        } else {
            VStack(spacing: 11) {
                ForEach(modules, id: \.descriptor.id) { module in
                    ToolSurface(tool: module)
                }
            }
        }
    }
}
