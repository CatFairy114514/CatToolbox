import Foundation

/// A restartable, cancellable loop for tools that need to sample local state periodically.
/// Each tick finishes before the next is scheduled. Use an actor for any blocking work in the callback.
@MainActor
public final class ToolPulse {
    public typealias Action = @MainActor @Sendable () async -> Void
    private var task: Task<Void, Never>?
    private var generation: UInt64 = 0
    public private(set) var running = false
    public init() {}
    public func start(every interval: Duration, immediately: Bool = true, action: @escaping Action) {
        stop()
        running = true
        let id = generation
        let delay = max(.milliseconds(100), interval)
        task = Task { [weak self] in
            if immediately && self?.generation == id && !Task.isCancelled { await action() }
            while self?.generation == id && !Task.isCancelled {
                do { try await Task.sleep(for: delay, tolerance: min(.milliseconds(150), delay / 10)) } catch {
                    break
                }
                guard self?.generation == id && !Task.isCancelled else { break }
                await action()
            }
        }
    }
    public func stop() {
        generation &+= 1
        task?.cancel()
        task = nil
        running = false
    }
    deinit { task?.cancel() }
}
