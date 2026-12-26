import Foundation
import Testing

@testable import CatToolbox

@Test func motionNeedsAVisibleInteractiveWindowAndOptIn() {
    for visible in [false, true] {
        for enabled in [false, true] {
            for reduce in [false, true] {
                for still in [false, true] {
                    let active = Motion.allowed(visible: visible, enabled: enabled, reduce: reduce, still: still)
                    #expect(active == ([visible, enabled, !reduce, !still].allSatisfy { $0 }))
                }
            }
        }
    }
    #expect(Motion.rate == 1)
}

@Test func embeddedDashboardKeepsFiveGraphsAndAlignedDividers() {
    for width in [508, 546, 599, 600, 698, 706, 768, 900, 1050, 1139, 1140, 1440] {
        for height in [410, 515, 597, 598, 642, 674, 675, 760, 840, 950, 1080] {
            let plan = BoardLayout(size: CGSize(width: width, height: height), monitor: false)
            let main = plan.size(for: .cpu)
            let mini = plan.size(for: .gpu)
            if plan.joined {
                #expect(main.width > mini.width)
                #expect(main.width + mini.width + 1 == plan.width)
                #expect(main.height == mini.height * 4 + 3)
                #expect(mini.width >= 208 && mini.height >= 68)
                #expect(main.height >= 284)
                #expect(plan.size(for: .memory) == mini)
                #expect(plan.size(for: .disk) == mini)
                #expect(plan.size(for: .network) == mini)
                if !plan.stacked {
                    #expect(abs(plan.mainPlotWidth - plan.processSize.width - plan.gap / 2) <= 0.5)
                }
            } else {
                #expect(plan.rail)
                #expect(main == mini)
                #expect(plan.size(for: .disk).height * 2 + 1 == plan.processSize.height)
            }
        }
    }
}
