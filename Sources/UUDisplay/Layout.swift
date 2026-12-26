import ClipboardCore
import Foundation

package enum UUDisplayStatus: Equatable, Sendable {
    case idle, unknown, suspended, waiting, conflict, settling, unsupported, failed
    case primary, mirrored

    package var text: String {
        switch self {
        case .idle: "等待其他设备通过 UU 控制这台 Mac"
        case .unknown: "暂时无法确认被控状态，已暂停调整"
        case .suspended: "等待屏幕或当前用户会话恢复"
        case .waiting: "本机正在被控，等待 UU 虚拟屏上线"
        case .conflict: "无法单独调整这组显示器，已保留原布局"
        case .settling: "正在核对主屏、镜像和显示模式"
        case .unsupported: "UU 暂未提供所需的 4K HiDPI 模式，已保留当前分辨率"
        case .failed: "系统未能完成切换，已停止重试。可重新打开开关再试"
        case .primary: "UU 已是主屏，内建屏离线"
        case .mirrored: "UU 已是主屏，内建屏正在镜像"
        }
    }

    package var warning: Bool {
        self == .unknown || self == .conflict || self == .unsupported || self == .failed
    }

    package var ready: Bool { self == .primary || self == .mirrored }
}

struct DisplayMode: Equatable {
    let width, height, pixelsWide, pixelsHigh: Int
    let hz: Double

    // The actual "UU远程 1" profile. Do not cache a transient display or mode ID.
    var matches: Bool {
        width == 1920 && height == 1080 && pixelsWide == 3840 && pixelsHigh == 2160
            && abs(hz - 60) < 0.1
    }
}

struct Display: Equatable {
    enum Role { case uu, builtIn, other }

    let id: UInt32
    var role: Role
    var main = false
    var sleeping = false
    var mirrors: UInt32?
    var inSet = false
    var mode: DisplayMode?

    static func role(builtIn: Bool, vendor: UInt32, model: UInt32, name: String?) -> Role {
        if builtIn { return .builtIn }
        // A mirror follower can be online without an NSScreen. Use the exact
        // hardware pair observed on this Mac in that case, never the list order.
        guard vendor == 0x5544 else { return .other }
        guard let name, !name.isEmpty else { return model == 0x5201 ? .uu : .other }
        let compact = name.filter { !$0.isWhitespace }.lowercased()
        for prefix in ["uu远程", "uuremote"] where compact.hasPrefix(prefix) {
            if compact.dropFirst(prefix.count).allSatisfy(\.isNumber) { return .uu }
        }
        return .other
    }
}

struct DisplayPlan: Equatable {
    let uu: UInt32
    let panel: UInt32?
    let detachUU: Bool
    let promote: Bool
    let mirrorPanel: Bool
    let changeMode: Bool

    var changesLayout: Bool { detachUU || promote || mirrorPanel }
}

enum DisplayDecision: Equatable {
    case report(UUDisplayStatus)
    case configure(DisplayPlan)

    static func evaluate(_ inbound: Connection, screens: () -> [Display]?) -> Self {
        switch inbound {
        case .idle: return .report(.idle)
        case .unknown: return .report(.unknown)
        case .active: break
        }
        guard let displays = screens(), !displays.isEmpty else { return .report(.suspended) }
        let candidates = displays.filter { $0.role == .uu }
        let panels = displays.filter { $0.role == .builtIn }
        guard let uu = candidates.first else { return .report(.waiting) }
        guard candidates.count == 1, panels.count <= 1, displays.count(where: \.main) == 1 else {
            return .report(.conflict)
        }
        let panel = panels.first
        guard !uu.sleeping, panel?.sleeping != true else { return .report(.suspended) }

        // Never break a mirroring group shared with another physical/virtual screen.
        let pair = Set([uu.id, panel?.id].compactMap { $0 })
        for display in displays {
            if let source = display.mirrors, pair.contains(display.id) != pair.contains(source) {
                return .report(.conflict)
            }
        }
        if (uu.inSet || panel?.inSet == true) && uu.mirrors == nil && panel?.mirrors == nil {
            return .report(.conflict)
        }
        if let source = uu.mirrors, source != panel?.id || panel?.mirrors != nil {
            return .report(.conflict)
        }
        if let source = panel?.mirrors, source != uu.id { return .report(.conflict) }
        let plan = DisplayPlan(
            uu: uu.id, panel: panel?.id, detachUU: uu.mirrors != nil, promote: !uu.main,
            mirrorPanel: panel != nil && (panel?.mirrors != uu.id || !uu.main),
            changeMode: uu.mode?.matches != true)
        if plan.changesLayout || plan.changeMode { return .configure(plan) }
        return .report(panel == nil ? .primary : .mirrored)
    }
}
