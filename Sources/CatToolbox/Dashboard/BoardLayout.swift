import SwiftUI

/// Use the actual window's content rectangle. Keep the same reading order at every width,
/// moving the device inspector below the plots if it would crowd the data.
struct BoardLayout {
    let embedded: Bool
    let inset: CGFloat
    let gap: CGFloat
    let width: CGFloat
    let heading: CGFloat
    let top: CGFloat
    let bottom: CGFloat
    let rail: Bool
    let stacked: Bool
    let expanded: Bool
    let roomy: Bool
    let primaryHeight: CGFloat
    let transferHeight: CGFloat
    let processSize: CGSize
    let statusSize: CGSize
    let dataWidth: CGFloat
    var primaryWidth: CGFloat { (dataWidth - 2) / 3 }
    var transferWidth: CGFloat { rail ? dataWidth - gap - processSize.width : (dataWidth - 1) / 2 }
    var boardHeight: CGFloat {
        heading + top + bottom + gap
            + (rail
                ? statusSize.height
                : primaryHeight + transferHeight + processSize.height + 2 * gap
                    + (stacked ? gap + statusSize.height : 0))
    }
    var radius: CGFloat { embedded ? ToolMetrics.cardRadius : expanded ? 26 : roomy ? 23 : 18 }
    var joined: Bool { embedded && !rail }

    var overviewHeight: CGFloat { primaryHeight + gap + transferHeight }
    var mainPlotWidth: CGFloat {
        stacked ? floor((width - 1) * 0.54) : processSize.width + floor(gap / 2)
    }

    func size(for metric: DashboardMetric) -> CGSize {
        if joined {
            return metric == .cpu
                ? CGSize(width: mainPlotWidth, height: overviewHeight)
                : CGSize(width: max(1, width - mainPlotWidth - 1), height: (overviewHeight - 3) / 4)
        }
        if metric == .network || metric == .disk {
            return CGSize(width: transferWidth, height: transferHeight)
        }
        return CGSize(width: primaryWidth, height: primaryHeight)
    }

    func detailHeight(in size: CGSize) -> CGFloat {
        let space = floor(size.height) - top - bottom - heading - gap
        return max(width < 600 ? 112 : 155, min(floor(width * 0.52), space - (width < 600 ? 416 : 377)))
    }

    init(size: CGSize, monitor: Bool) {
        embedded = !monitor
        rail = size.width >= 1140 && size.height >= 675
        stacked = !rail && (size.width < 600 || (size.width < 1140 && size.height >= max(850, size.width * 0.95)))
        expanded = size.width >= 1540 && size.height >= 875
        roomy = size.width >= 1080 && size.height >= 720
        let short = size.height < 598
        inset =
            !monitor
            ? min(42, max(22, size.width * 0.043)) : expanded ? 30 : roomy ? 24 : size.width >= 680 ? 17 : 12
        width = max(1, floor(size.width - 2 * inset))
        gap = short ? 9 : expanded ? 22 : roomy ? 18 : 13
        top = short ? 2 : monitor ? (roomy ? 9 : 5) : 4
        bottom = short ? 8 : roomy ? inset : 15
        heading = short ? 48 : expanded ? 64 : roomy ? 56 : 54
        let available = floor(size.height) - top - bottom - heading - gap
        if rail {
            let side = max(264, min(440, floor(width * 0.224)))
            dataWidth = width - gap - side
            let rows = max(available - gap, 480)
            primaryHeight = floor(rows * 0.431)
            let lower = rows - primaryHeight
            transferHeight = (lower - 1) / 2
            processSize = CGSize(width: floor((dataWidth - gap) * 0.545), height: lower)
            statusSize = CGSize(width: side, height: rows + gap)
        } else {
            dataWidth = width
            let status = stacked ? max(240, min(342, floor(available * 0.28))) : 0
            let rows = available - gap * (stacked ? 3 : 2) - status
            let primary = max(153, floor(rows * 0.351))
            let transfers = max(124, floor(rows * 0.287))
            primaryHeight = primary
            transferHeight = transfers
            let table = max(156, rows - primary - transfers)
            let side = max(232, floor(width * 0.388))
            processSize = CGSize(width: stacked ? width : width - side - gap, height: table)
            statusSize = CGSize(width: stacked ? width : side, height: stacked ? status : table)
        }
    }
}

/// One continuous surface per group. Dividers leave room for the corner curves.
struct BoardSheet: ViewModifier {
    let radius: CGFloat
    var embedded = false
    var device = false
    var grouped = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    func body(content: Content) -> some View {
        let night = scheme == .dark
        let base = night ? Color(rgb: 0x25272c) : .white
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if grouped {
            content
        } else if embedded {
            content.tile(radius)
        } else {
            content.background {
                shape.fill(base)
                    .overlay {
                        if device && !solid {
                            shape.fill(
                                LinearGradient(
                                    colors: [
                                        Color(rgb: night ? 0x27344c : 0xe1edff), base.opacity(0),
                                    ], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45)))
                        }
                    }
                    .overlay {
                        shape.strokeBorder(
                            Color.primary.opacity(contrast == .increased ? 0.28 : night ? 0.082 : 0.053),
                            lineWidth: 1
                        )
                    }
                    .shadow(color: Color.black.opacity(solid ? 0 : night ? 0.085 : 0.032), radius: 5, y: 2)
            }
        }
    }
}

struct BoardDivider: View {
    let vertical: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Rectangle().fill(Color.primary.opacity(scheme == .dark ? 0.099 : 0.08))
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .padding(vertical ? .vertical : .horizontal, 18)
            .accessibilityHidden(true)
    }
}
