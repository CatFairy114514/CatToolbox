import Foundation

/// Pure value state. Only incident summaries survive an app restart. No minute or counter does.
struct ResourceRules {
    private var window = ResourceWindow()
    private var safe: [WatchKey: Int] = [:]
    private var redCooling = 0
    private(set) var active: WatchIncident?

    init(restored: WatchIncident? = nil) {
        if let restored, restored.ongoing {
            active = restored
            interrupt()
        }
    }

    mutating func interrupt() {
        window.clear()
        safe.removeAll()
        redCooling = 0
        guard var event = active else { return }
        for i in event.causes.indices where event.causes[i].active {
            event.causes[i].uncertain = true
            event.causes[i].gap = true
        }
        event.hasGap = true
        active = event
    }

    mutating func evaluate(
        _ sample: ResourceSample, at time: Date, tick: TimeInterval, extra: Bool = false
    ) -> WatchEvaluation {
        var frame = WatchFrame(sample, time: time, tick: tick)
        let step = window.append(&frame, extra: extra)
        if step.gap {
            safe.removeAll()
            redCooling = 0
        }
        var activeKeys: Set<WatchKey> = [.services, .swap, .disk]
        if step.minute && frame.point.censusIssue == nil && frame.point.windowCount == WatchLimits.window {
            var count = 0
            for id in frame.values.keys {
                guard let trend = window.growth(id) else { continue }
                count += 1
                if trend.triggered { activeKeys.insert(.growth(id)) }
            }
            frame.point.evaluatedProcesses = count
        }
        let point = frame.point
        let before = active
        var event = before ?? WatchIncident(opened: time, last: time, point: point)
        if step.gap && before != nil { event.hasGap = true }
        var causes = Dictionary(uniqueKeysWithValues: event.causes.map { ($0.key, $0) })
        for item in event.causes where item.active { activeKeys.insert(item.key) }
        for key in activeKeys {
            let prior = causes[key]
            let current = prior?.active == true ? prior : nil
            let reading = reading(for: key, frame: frame, minute: step.minute, prior: current)
            var cause = resolve(
                key, prior: current, reading: reading, minute: step.minute, time: time)
            if let old = prior, !old.active, let new = cause {
                // Keep the first detection and the most extreme value if another reason
                // kept this incident open between two appearances of this cause.
                var merged = old
                merged.ended = nil
                merged.confirmedExit = nil
                merged.level = new.level
                merged.peak = max(old.peak, new.peak)
                merged.value = new.value
                merged.lowerBound = new.lowerBound
                merged.uncertain = new.uncertain
                merged.observe(new.worst, lowerBound: new.worstIsBound)
                cause = merged
            }
            if var cause {
                if cause.firstValue == nil {
                    cause.firstValue = cause.value
                    cause.firstIsBound = cause.lowerBound
                }
                if prior?.worst != cause.worst || prior?.worstIsBound != cause.worstIsBound {
                    cause.worstAt = time
                    if key == .services { cause.targetsAtPeak = point.targets }
                }
                causes[key] = cause
            }
        }

        guard !causes.isEmpty else {
            return WatchEvaluation(point: point, event: nil, notify: false, transition: false)
        }
        event.causes = causes.values.sorted { $0.key.order < $1.key.order }
        event.include(point, time: time)
        // An unreadable previous red cause must not suppress a newly observed yellow cause.
        // Re-observing the same open risk, including after restart, is not an escalation.
        let baseline =
            before?.causes.filter {
                $0.active && causes[$0.key]?.uncertain != true
                    && (!$0.uncertain || causes[$0.key]?.active == true)
            }.map(\.level).max()
            ?? .clear
        let notify = event.ongoing && event.level > baseline
        let transition =
            before == nil || !event.ongoing || before?.level != event.level || before?.unknown != event.unknown
            || before?.causes.count != event.causes.count
            || zip(before?.causes ?? [], event.causes).contains { a, b in
                a.active != b.active || a.level != b.level || a.uncertain != b.uncertain
            }
        active = event.ongoing ? event : nil
        if active == nil {
            safe.removeAll()
            redCooling = 0
        }
        return WatchEvaluation(point: point, event: event, notify: notify, transition: transition)
    }

    private enum Reading {
        case missing(Int64? = nil)
        case gone
        case keep(Int64)
        case observed(
            Int64, trigger: WatchLevel, safe: Bool, bound: Bool = false, name: String? = nil,
            growth: GrowthWindow? = nil)
    }

    private func reading(
        for key: WatchKey, frame: WatchFrame, minute: Bool, prior: WatchCause?
    ) -> Reading {
        let point = frame.point
        switch key {
        case .services:
            if point.focusComplete && point.focusCount == 0 { return .gone }
            guard let value = point.focus else { return .missing() }
            if !point.focusComplete && value <= WatchLimits.focus { return .missing(value) }
            return .observed(
                value, trigger: value > WatchLimits.focus ? .yellow : .clear,
                safe: value <= WatchLimits.focusClear,
                bound: !point.focusComplete)
        case .swap:
            guard let value = point.swap else { return .missing() }
            return .observed(
                value, trigger: value > WatchLimits.swap ? .yellow : .clear, safe: value <= WatchLimits.swapClear)
        case .disk:
            guard let value = point.disk else { return .missing() }
            let severity: WatchLevel =
                value < WatchLimits.urgent ? .red : value < WatchLimits.low ? .orange : .clear
            return .observed(value, trigger: severity, safe: value >= WatchLimits.lowClear)
        case .growth(let id):
            if frame.didExit(id) { return .gone }
            guard point.censusIssue == nil, let bytes = frame.values[id] else { return .missing() }
            guard minute else { return .keep(bytes) }
            guard let trend = window.growth(id) else { return .missing(bytes) }
            return .observed(
                bytes, trigger: trend.triggered ? .yellow : .clear, safe: !trend.triggered,
                name: WatchValue.safeName(frame.rows[id.pid]?.name), growth: trend)
        }
    }

    private mutating func resolve(
        _ key: WatchKey, prior: WatchCause?, reading: Reading, minute: Bool, time: Date
    ) -> WatchCause? {
        switch reading {
        case .keep(let value):
            guard var old = prior else { return nil }
            old.value = value
            old.observe(value, lowerBound: false)
            return old
        case .gone:
            safe[key] = nil
            guard var old = prior else { return nil }
            old.ended = time
            old.confirmedExit = true
            old.uncertain = false
            old.value = nil
            return old
        case .missing(let bytes):
            safe[key] = nil
            if key == .disk { redCooling = 0 }
            guard var old = prior else { return nil }
            old.value = bytes
            old.lowerBound = key == .services && bytes != nil
            if let bytes { old.observe(bytes, lowerBound: old.lowerBound) }
            old.uncertain = true
            old.gap = true
            return old
        case .observed(let bytes, let trigger, let isSafe, let bound, let name, let trend):
            guard prior != nil || trigger != .clear else { return nil }
            var cause =
                prior
                ?? WatchCause(
                    key: key, first: time, level: trigger, peak: trigger, name: name,
                    baseline: trend?.first, trendStart: trend?.since, value: bytes, worst: bytes,
                    lowerBound: bound, worstIsBound: bound)
            cause.uncertain = false
            cause.value = bytes
            cause.lowerBound = bound
            cause.observe(bytes, lowerBound: bound)
            cause.level = max(cause.level, trigger)
            cause.peak = max(cause.peak, cause.level)
            if !isSafe {
                safe[key] = nil
            } else if minute {
                safe[key, default: 0] += 1
            }
            if key == .disk && cause.level == .red {
                if bytes < WatchLimits.urgentClear {
                    redCooling = 0
                } else if minute {
                    redCooling += 1
                }
                if redCooling >= WatchLimits.recovery {
                    redCooling = 0
                    if safe[key, default: 0] < WatchLimits.recovery { cause.level = .orange }
                }
            }
            let votes = key.isGrowth ? WatchLimits.calmWindows : WatchLimits.recovery
            if safe[key, default: 0] >= votes {
                cause.ended = time
                safe[key] = nil
                if key == .disk { redCooling = 0 }
            }
            return cause
        }
    }
}

extension WatchCause {
    fileprivate mutating func observe(_ bytes: Int64, lowerBound: Bool) {
        if (key == .disk ? bytes < worst : bytes > worst) || (bytes == worst && !lowerBound) {
            worst = bytes
            worstIsBound = lowerBound
        }
    }
}

extension WatchKey {
    fileprivate var order: Int64 {
        switch self {
        case .disk: 0
        case .swap: 1
        case .services: 2
        case .growth(let id): 3 + Int64(id.pid)
        }
    }
}
