import Foundation
import Observation

enum DashboardInterval: Int, CaseIterable, Sendable {
    case one = 1
    case two = 2
    case five = 5
}

@MainActor @Observable final class DashboardModel {
    enum Suspension: Hashable { case sleep, display, session }
    typealias Read = @Sendable () async -> DashboardSnapshot

    @ObservationIgnored private let read: Read?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var suspended = Set<Suspension>()
    @ObservationIgnored private var fullWindow = false
    private(set) var hideProcessNames = false
    private(set) var machine: MachineStatus?
    private(set) var history: DashboardHistory
    private(set) var paused = false
    private(set) var interval: DashboardInterval = .two
    var metric = DashboardMetric.network {
        didSet { if metric != oldValue { trace = .all } }
    }
    private(set) var trace = DashboardTrace.all
    func select(_ metric: DashboardMetric, trace: DashboardTrace = .all) {
        self.metric = metric
        self.trace = trace.compatible(with: metric) ? trace : .all
    }
    func toggleTrace(_ value: DashboardTrace) {
        select(metric, trace: value == trace ? .all : value)
    }
    var range = DashboardRange.minute
    var sampling: Bool { job != nil }
    var preview: Bool { read == nil }
    // A paused panel intentionally freezes its last reading. Reopening a live panel must
    // never briefly present the previous session's transfer rate as current.
    var displayedPoint: DashboardPoint? { paused || preview ? history.points.last : history.current }
    var priming: Bool { !paused && !preview && (history.current?.startsSegment ?? true) }

    // CPU ticks and interface bytes require two live measurements. Only the
    // first pair uses this short interval. Do not sample while hidden.
    private static let initialGap: Duration = .milliseconds(200)

    init(read: Read? = DashboardReader.capture, history: DashboardHistory = DashboardHistory()) {
        self.read = read
        self.history = history
    }

    func setVisible(_ value: Bool, full: Bool = false) {
        let newFull = value && full
        guard value != visible || newFull != fullWindow else { return }
        visible = value
        if newFull != fullWindow {
            fullWindow = newFull
            job?.cancel()
            job = nil
            if !newFull && !preview { machine = nil }
        }
        reconcile()
    }

    func setNamesHidden(_ hidden: Bool) {
        guard hideProcessNames != hidden else { return }
        hideProcessNames = hidden
        if hidden && !preview, let redacted = machine?.processes?.anonymized {
            machine?.processes = redacted
        }
        if fullWindow && !preview {
            job?.cancel()
            job = nil
            reconcile()
        }
    }

    #if DEBUG
        func useFixtureMachine(_ value: MachineStatus?) {
            if preview { machine = value }
        }
    #endif

    func suspend(_ reason: Suspension, _ value: Bool) {
        if value { suspended.insert(reason) } else { suspended.remove(reason) }
        reconcile()
    }

    func togglePause() {
        paused.toggle()
        reconcile()
    }

    func setInterval(_ newValue: DashboardInterval) {
        guard interval != newValue else { return }
        interval = newValue
        if let job {
            job.cancel()
            self.job = nil
            reconcile(waitFirst: true)
        }
    }

    private func reconcile(waitFirst: Bool = false) {
        if !preview && !suspended.isEmpty { machine = nil }
        guard let read, visible, !paused, suspended.isEmpty else {
            job?.cancel()
            job = nil
            history.invalidateBaseline()
            return
        }
        guard job == nil else { return }
        let seconds = interval.rawValue
        let full = fullWindow
        let showNames = !hideProcessNames
        let baseline = history.current
        let initialGap = Self.initialGap
        let startFresh = !waitFirst || baseline == nil
        let initialDelay = baseline?.startsSegment == true ? initialGap : .seconds(seconds)
        // Start the baseline in parallel with SwiftUI building the panel. The
        // main actor only publishes readings. Hidden views cancel this task.
        job = Task.detached(priority: .userInitiated) { [weak self] in
            var sensors = MachineSampler()
            var first = startFresh
            var delay: Duration = first ? .zero : initialDelay
            while !Task.isCancelled {
                if delay > .zero {
                    let tolerance: Duration = delay < .seconds(1) ? .milliseconds(8) : .milliseconds(50)
                    do { try await Task.sleep(for: delay, tolerance: tolerance) } catch { return }
                }
                guard !Task.isCancelled, self != nil else { return }
                var next = await read()
                let collected = ContinuousClock.now
                let machine = full ? sensors.capture(into: &next, interval: seconds, showNames: showNames) : nil
                guard !Task.isCancelled, await self?.publish(next, machine: machine, interval: seconds) == true
                else { return }
                // Publishing may wait for the first layout pass. Include that time in the initial gap.
                delay = first ? max(.zero, initialGap - collected.duration(to: .now)) : .seconds(seconds)
                first = false
            }
        }
    }

    private func publish(_ snapshot: DashboardSnapshot, machine: MachineStatus?, interval: Int) -> Bool {
        guard !Task.isCancelled, visible, !paused, suspended.isEmpty else { return false }
        history.add(snapshot, interval: interval)
        if self.machine != machine { self.machine = machine }
        return true
    }
}
