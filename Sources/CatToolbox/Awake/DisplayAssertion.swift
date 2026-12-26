import Foundation
import IOKit.pwr_mgt

@MainActor protocol DisplayPower: AnyObject {
    func acquire(seconds: TimeInterval) -> Bool
    func release() -> Bool
}

/// One display assertion per tool. macOS enforces the timeout independently of the UI timer.
/// Turn-off (rather than release) leaves ownership of the handle with this object until cleanup.
@MainActor
final class DisplayAssertion: DisplayPower {
    static let name = "CatToolbox.DisplayAwake"
    private var handle: IOPMAssertionID?

    func acquire(seconds: TimeInterval) -> Bool {
        guard handle == nil, seconds.isFinite, seconds > 0 else { return false }
        var id = IOPMAssertionID(0)
        let status = IOPMAssertionCreateWithDescription(
            kIOPMAssertPreventUserIdleDisplaySleep as CFString, Self.name as CFString,
            "Cat 的工具箱 · 屏幕常亮" as CFString, nil, nil,
            seconds.rounded(.up), kIOPMAssertionTimeoutActionTurnOff as CFString, &id)
        guard status == kIOReturnSuccess, id != 0 else { return false }
        handle = id
        return true
    }

    func release() -> Bool {
        guard let id = handle else { return true }
        guard IOPMAssertionRelease(id) == kIOReturnSuccess else { return false }
        handle = nil
        return true
    }

    deinit {
        if let id = handle { IOPMAssertionRelease(id) }
    }
}
