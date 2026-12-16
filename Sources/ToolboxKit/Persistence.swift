import Foundation
import Observation
import SwiftUI

public struct SettingsStore: Sendable {
    public let file: URL
    public init(file: URL) { self.file = file }
    public func read<T: Decodable>(_ type: T.Type) -> T? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    public func write<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
    }
}

public struct ToolLayout: Codable, Equatable, Sendable {
    public private(set) var order: [String] = []
    public private(set) var hidden: Set<String> = []
    public init() {}
    public var visible: [String] { order.filter { !hidden.contains($0) } }
    public mutating func merge(_ descriptors: [ToolDescriptor]) {
        let ids = Set(descriptors.map(\.id))
        var known = Set<String>()
        order = order.filter { ids.contains($0) && known.insert($0).inserted }
        hidden.formIntersection(ids)
        for d in descriptors where known.insert(d.id).inserted {
            order.append(d.id)
            if !d.pinByDefault { hidden.insert(d.id) }
        }
    }
    public mutating func show(_ id: String, _ visible: Bool) {
        guard order.contains(id) else { return }
        if visible { hidden.remove(id) } else { hidden.insert(id) }
    }
    public mutating func shift(_ id: String, by direction: Int) {
        guard let from = order.firstIndex(of: id), direction == -1 || direction == 1 else { return }
        let to = from + direction
        if order.indices.contains(to) { order.swapAt(from, to) }
    }
    public mutating func move(from indices: IndexSet, to destination: Int) {
        guard indices.allSatisfy(order.indices.contains), (0...order.count).contains(destination) else { return }
        order.move(fromOffsets: indices, toOffset: destination)
    }
}

public struct Activity: Identifiable, Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, Equatable, CaseIterable {
        case info, paused, resumed, warning, setting
    }
    public let id: UUID
    public let time: Date
    public let source: String
    public let title: String
    public let message: String
    public let kind: Kind
    public init(
        time: Date = Date(), source: String = "host", title: String = "Cat的工具箱", message: String,
        kind: Kind = .info
    ) {
        self.id = UUID()
        self.time = time
        self.source = source
        self.title = title
        self.message = message
        self.kind = kind
    }
}

@MainActor
@Observable
public final class ActivityJournal {
    public static let limit = 150
    public private(set) var items: [Activity]
    public private(set) var writeFailed = false
    private let store: SettingsStore
    public init(directory: URL) {
        store = SettingsStore(file: directory.appendingPathComponent("activity.json"))
        let previous = store.read([Activity].self) ?? []
        items = Array(previous.prefix(Self.limit))
    }
    public func append(
        source: String = "host", title: String = "Cat的工具箱",
        message: String, kind: Activity.Kind = .info
    ) {
        if let first = items.first, first.message == message, first.source == source,
            first.kind == kind, Date().timeIntervalSince(first.time) < 3
        {
            return
        }
        items.insert(Activity(source: source, title: title, message: message, kind: kind), at: 0)
        if items.count > Self.limit { items.removeLast(items.count - Self.limit) }
        save()
    }
    public func clear() {
        items.removeAll()
        save()
    }
    private func save() {
        do {
            try store.write(items)
            writeFailed = false
        } catch { writeFailed = true }
    }
}
