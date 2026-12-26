import Foundation
import Synchronization

/// A slow OS call cannot hold the other measurements hostage. Only one outstanding call
/// per metric is allowed, even after a timeout. A late completion cannot overwrite a new sample.
final class SamplingLane: Sendable {
    private let busy = Mutex(false)

    func read<T: Sendable>(
        timeout: Duration = .seconds(2),
        _ body: @escaping @Sendable () -> Result<T, SampleIssue>
    ) async -> Result<T, SampleIssue> {
        let admitted = busy.withLock { running -> Bool in
            guard !running else { return false }
            running = true
            return true
        }
        guard admitted else { return .failure(.timeout) }
        return await withCheckedContinuation { continuation in
            let reply = Mutex(Optional(continuation))
            let timer = Task {
                do { try await Task.sleep(for: timeout) } catch { return }
                reply.withLock {
                    $0?.resume(returning: .failure(.timeout))
                    $0 = nil
                }
            }
            DispatchQueue.global(qos: .utility).async { [self] in
                let result = body()
                busy.withLock { $0 = false }
                timer.cancel()
                reply.withLock {
                    $0?.resume(returning: result)
                    $0 = nil
                }
            }
        }
    }
}

final class ResourceSampler: Sendable {
    private let disk = SamplingLane()
    private let swap = SamplingLane()
    private let processes = SamplingLane()

    @concurrent func read() async -> ResourceSample {
        let space = await disk.read(ResourceReader.disk)
        let used: ResourceSample.Bytes =
            Task.isCancelled ? .failure(.temporary) : await swap.read(ResourceReader.swap)
        let rows: Result<[ProcessReading], SampleIssue> =
            Task.isCancelled ? .failure(.temporary) : await processes.read(ResourceReader.processes)
        return ResourceSample(disk: space, swap: used, processes: rows)
    }
}

extension ResourceRules {
    @concurrent func advance(
        _ sample: ResourceSample, at time: Date, tick: TimeInterval, extra: Bool
    ) async -> (ResourceRules, WatchEvaluation) {
        var rules = self
        let result = rules.evaluate(sample, at: time, tick: tick, extra: extra)
        return (rules, result)
    }
}
