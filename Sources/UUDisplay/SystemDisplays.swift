import AppKit
import ClipboardCore

@MainActor
protocol DisplayDriver {
    func inspect() -> DisplayDecision
    func apply(_ plan: DisplayPlan) -> DisplayApplyResult
}

enum DisplayApplyResult { case submitted, stale, unsupported, failed }

@MainActor
struct SystemDisplays: DisplayDriver {
    var canRun: @MainActor () -> Bool = { true }

    private var foreground: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?[kCGSessionOnConsoleKey as String] as? Bool == true && canRun()
    }

    func inspect() -> DisplayDecision {
        guard foreground else { return .report(.suspended) }
        return .evaluate(RemoteState.uuInbound(), screens: online)
    }

    private func online() -> [Display]? {
        // Active displays and NSScreen.screens can both omit mirror followers.
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success,
            count > 0, count < ids.count
        else { return nil }
        var names = [CGDirectDisplayID: String]()
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber {
                names[number.uint32Value] = screen.localizedName
            }
        }
        let main = CGMainDisplayID()
        var result = [Display]()
        for id in ids.prefix(Int(count)) {
            guard id != kCGNullDirectDisplay, CGDisplayIsOnline(id) != 0 else { return nil }
            let role = Display.role(
                builtIn: CGDisplayIsBuiltin(id) != 0, vendor: CGDisplayVendorNumber(id),
                model: CGDisplayModelNumber(id), name: names[id])
            let source = CGDisplayMirrorsDisplay(id)
            result.append(
                Display(
                    id: id, role: role, main: id == main, sleeping: CGDisplayIsAsleep(id) != 0,
                    mirrors: source == kCGNullDirectDisplay ? nil : source,
                    inSet: CGDisplayIsInMirrorSet(id) != 0,
                    mode: role == .uu ? CGDisplayCopyDisplayMode(id).map(DisplayMode.init) : nil))
        }
        return result
    }

    private func targetMode(_ id: CGDirectDisplayID) -> CGDisplayMode? {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        let modes = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]
        return modes?.filter { $0.isUsableForDesktopGUI() && DisplayMode($0).matches }
            .min { abs($0.refreshRate - 60) < abs($1.refreshRate - 60) }
    }

    func apply(_ plan: DisplayPlan) -> DisplayApplyResult {
        let mode = plan.changeMode ? targetMode(plan.uu) : nil
        // A reverse mirror can restrict available modes until the master is
        // switched. Apply the roles first, then re-query on the next pass.
        if !plan.changesLayout && mode == nil { return .unsupported }
        guard inspect() == .configure(plan) else { return .stale }
        var ref: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&ref) == .success, let ref else { return .failed }
        return plan.submit(
            modeAvailable: mode != nil,
            stage: { step in
                switch step {
                case .detach(let id): CGConfigureDisplayMirrorOfDisplay(ref, id, kCGNullDirectDisplay) == .success
                case .primary(let id): CGConfigureDisplayOrigin(ref, id, 0, 0) == .success
                case .mirror(let panel, let source):
                    CGConfigureDisplayMirrorOfDisplay(ref, panel, source) == .success
                case .profile(let id): CGConfigureDisplayWithDisplayMode(ref, id, mode, nil) == .success
                }
            },
            valid: { inspect() == .configure(plan) },
            cancel: { CGCancelDisplayConfiguration(ref) },
            commit: { CGCompleteDisplayConfiguration(ref, .forSession) == .success })
    }

    /// Inspect the real display list without beginning a display transaction.
    static func diagnostic() -> String {
        let driver = SystemDisplays()
        let displays = driver.online() ?? []
        let inbound = RemoteState.uuInbound()
        let uu = displays.filter { $0.role == .uu }
        let builtIn = displays.contains { $0.role == .builtIn }
        let target = uu.first
        let exact = target?.mode?.matches == true
        let supported = target.map { driver.targetMode($0.id) != nil } ?? false
        let status: String
        switch driver.inspect() {
        case .report(let state): status = state.text
        case .configure: status = "需要调整（仅读取，未执行）"
        }
        return "inbound=\(inbound.rawValue) uu=\(uu.count) builtIn=\(builtIn) main=\(target?.main == true) "
            + "profileMatch=\(exact) profileAvailable=\(supported) · \(status)"
    }
}

extension DisplayMode {
    init(_ mode: CGDisplayMode) {
        self.init(
            width: mode.width, height: mode.height, pixelsWide: mode.pixelWidth,
            pixelsHigh: mode.pixelHeight, hz: mode.refreshRate)
    }
}

extension DisplayPlan {
    enum Step: Equatable {
        case detach(UInt32)
        case primary(UInt32)
        case mirror(UInt32, UInt32)
        case profile(UInt32)
    }

    // Never move a follower after mirroring it. A new origin would undo its mirror.
    func submit(
        modeAvailable: Bool, stage: (Step) -> Bool, valid: () -> Bool, cancel: () -> Void,
        commit: () -> Bool
    ) -> DisplayApplyResult {
        var steps = [Step]()
        if detachUU { steps.append(.detach(uu)) }
        if promote { steps.append(.primary(uu)) }
        if mirrorPanel, let panel { steps.append(.mirror(panel, uu)) }
        if changeMode && modeAvailable { steps.append(.profile(uu)) }
        guard !steps.isEmpty, steps.allSatisfy(stage) else {
            cancel()
            return .failed
        }
        guard valid() else {
            cancel()
            return .stale
        }
        // Completion consumes the configuration even on failure.
        return commit() ? .submitted : .failed
    }
}
