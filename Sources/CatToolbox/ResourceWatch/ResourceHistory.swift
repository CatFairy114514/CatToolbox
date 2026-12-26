import Foundation

/// Only compact incident summaries enter this file. Raw process lists and trends are never Codable.
struct ResourceHistory {
    static let maxBytes = 1_000_000
    static let maxItems = 100
    static let lifetime: TimeInterval = 30 * 86_400
    static let retryDelay: TimeInterval = 900

    let file: URL
    private(set) var items: [WatchIncident] = []
    private(set) var failed = false
    private(set) var writeAttempts = 0
    private var retryAt: TimeInterval?
    private var dirty = false
    private var lastWrite: TimeInterval?
    private let memoryOnly: Bool
    var active: WatchIncident? { items.first(where: \.ongoing) }

    init(directory: URL, now: Date = .now, memoryOnly: Bool = false) {
        file = directory.appendingPathComponent("alerts.json")
        self.memoryOnly = memoryOnly
        guard !memoryOnly, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: Self.maxBytes + 1) ?? Data()
            guard data.count <= Self.maxBytes else { throw CocoaError(.fileReadCorruptFile) }
            let contents = try JSONDecoder().decode([WatchIncident].self, from: data)
            guard Set(contents.map(\.id)).count == contents.count, contents.filter(\.ongoing).count <= 1,
                contents.allSatisfy({ Set($0.causes.map(\.key)).count == $0.causes.count })
            else { throw CocoaError(.fileReadCorruptFile) }
            items = contents
            prune(now: now)
        } catch {
            failed = true
        }
    }

    mutating func apply(_ evaluation: WatchEvaluation, now: Date, tick: TimeInterval) {
        var changed = evaluation.transition
        if let event = evaluation.event {
            let old = items.first
            if old?.id == event.id { items.removeFirst() }
            items.insert(event, at: 0)
            // Save new extremes, never the entire minute series. Unchanged readings are coalesced.
            changed =
                changed || old?.minimumDisk != event.minimumDisk || old?.maximumSwap != event.maximumSwap
                || old?.causes.map(\.worst) != event.causes.map(\.worst)
            dirty = true
        }
        let count = items.count
        prune(now: now)
        changed = changed || count != items.count
        if changed || (dirty && tick - (lastWrite ?? -.infinity) >= Self.retryDelay) {
            flush(tick: tick)
        }
    }

    mutating func clearFinished(tick: TimeInterval, includeOpen: Bool = false) {
        items.removeAll { includeOpen || !$0.ongoing }
        retryAt = nil
        dirty = true
        flush(tick: tick)
    }

    private mutating func prune(now: Date) {
        let count = items.count
        items.removeAll { ($0.ended.map { now.timeIntervalSince($0) > Self.lifetime }) == true }
        if items.count > Self.maxItems { items.removeLast(items.count - Self.maxItems) }
        if items.count != count { dirty = true }
    }

    mutating func flush(tick: TimeInterval) {
        guard dirty, !memoryOnly, retryAt.map({ tick >= $0 }) ?? true else { return }
        writeAttempts += 1
        do {
            let encoder = JSONEncoder()
            var data = try encoder.encode(items)
            while data.count > Self.maxBytes, let i = items.lastIndex(where: { !$0.ongoing }) {
                items.remove(at: i)
                data = try encoder.encode(items)
            }
            guard data.count <= Self.maxBytes else { throw CocoaError(.fileWriteOutOfSpace) }
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try data.write(to: file, options: .atomic)
            lastWrite = tick
            failed = false
            dirty = false
            retryAt = nil
        } catch {
            failed = true
            retryAt = tick + Self.retryDelay
        }
    }
}
