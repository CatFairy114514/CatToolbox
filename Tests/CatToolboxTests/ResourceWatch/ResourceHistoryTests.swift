import Foundation
import Testing

@testable import CatToolbox

struct ResourceHistoryTests {
    typealias F = WatchFixture

    @Test func t06TimeoutIgnoresLateResultsAndDoesNotQueueReads() async throws {
        let lane = SamplingLane()
        let block = DispatchSemaphore(value: 0)
        let result: ResourceSample.Bytes = await lane.read(timeout: .milliseconds(30)) {
            _ = block.wait(timeout: .now() + 2)
            return .success(1)
        }
        #expect(result == .failure(.timeout))
        let other = SamplingLane()
        let unaffected: ResourceSample.Bytes = await other.read { .success(10) }
        #expect(unaffected == .success(10))
        let repeated: ResourceSample.Bytes = await lane.read { .success(2) }
        #expect(repeated == .failure(.timeout))
        block.signal()
        let end = ContinuousClock.now.advanced(by: .seconds(2))
        var current: ResourceSample.Bytes = .failure(.timeout)
        while current == .failure(.timeout) && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(10))
            current = await lane.read { .success(3) }
        }
        #expect(current == .success(3))
    }

    @Test func t06FullDiskStillAlertsAndThrottlesRetries() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        try Data().write(to: path)
        var book = ResourceHistory(directory: path)
        var rules = ResourceRules()
        for m in 0...10 {
            let sample = rules.feed(m, disk: 4 * F.gb - Int64(m))
            book.apply(sample, now: F.start, tick: Double(m * 60))
            #expect(sample.notify == (m == 0))
        }
        #expect(book.writeAttempts == 1 && book.failed && book.active?.level == .red)
        #expect(book.active?.minimumDisk == 4 * F.gb - 10)
        try FileManager.default.removeItem(at: path)
        book.flush(tick: 910)
        #expect(!book.failed && book.writeAttempts == 2)
        let restored = ResourceHistory(directory: path, now: F.start)
        #expect(restored.active?.id == book.active?.id)
    }

    @Test func t08OnlySummariesPersistAndActiveEventsSurviveCleanup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let other = root.appendingPathComponent("other")
        var book = ResourceHistory(directory: root, now: F.start)
        var rules = ResourceRules()
        for m in 0...300 {
            let result = rules.feed(
                m, disk: (m.isMultiple(of: 3) ? 4 : 20) * F.gb,
                rows: [F.process(125, F.gb, name: "UnrelatedPrivateProcess")])
            book.apply(result, now: F.start.addingTimeInterval(Double(m * 60)), tick: Double(m * 60))
        }
        #expect(book.items.count == 100)
        #expect(book.items.first?.ongoing == true)
        let data = try Data(contentsOf: book.file)
        #expect(data.count <= ResourceHistory.maxBytes)
        #expect(!String(decoding: data, as: UTF8.self).contains("UnrelatedPrivateProcess"))
        let aged = ResourceHistory(directory: root, now: F.start.addingTimeInterval(31 * 86400))
        #expect(aged.items.count == 1 && aged.active?.id == book.active?.id)
        try Data([1, 2]).write(to: other)
        book.clearFinished(tick: 20000)
        #expect(book.items.count == 1 && book.active != nil)
        #expect(try Data(contentsOf: other) == Data([1, 2]))
        #expect(WatchValue.safeName("/tmp/private/file") == nil)
        #expect(WatchValue.safeName("unsafe\nname") == nil)
        book.clearFinished(tick: 21000, includeOpen: true)
        #expect(book.items.isEmpty && ResourceHistory(directory: root).items.isEmpty)
    }

    @Test func t08LargeIncidentLimitTrimsOldestAndCorruptionDoesNotCrash() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var book = ResourceHistory(directory: root, now: F.start)
        var rules = ResourceRules()
        let result = rules.feed(0, disk: F.gb)
        var event = try #require(result.event)
        for index in 1...190 {
            event.causes.append(
                WatchCause(
                    key: .growth(ProcessID(pid: Int32(index), start: 100)), first: F.start,
                    level: .yellow, peak: .yellow, name: String(repeating: "X", count: 70),
                    value: 2 * F.gb, worst: 3 * F.gb, ended: F.start))
        }
        for i in 0..<24 {
            event.id = UUID()
            event.ended = F.start.addingTimeInterval(Double(i))
            let r = WatchEvaluation(point: result.point, event: event, notify: false, transition: true)
            book.apply(r, now: F.start, tick: Double(i * 60))
        }
        #expect(book.items.count < 24 && book.items.first?.id == event.id && !book.failed)
        #expect(try Data(contentsOf: book.file).count <= 1_000_000)
        try Data("invalid".utf8).write(to: book.file)
        let corrupt = ResourceHistory(directory: root)
        #expect(corrupt.failed && corrupt.items.isEmpty)
    }

    @Test func healthySamplesDoNotWriteAtAll() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var book = ResourceHistory(directory: root)
        var rules = ResourceRules()
        for m in 0...60 { book.apply(rules.feed(m), now: .now, tick: Double(m * 60)) }
        #expect(book.writeAttempts == 0 && !FileManager.default.fileExists(atPath: root.path))
    }
}
