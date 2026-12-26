import Foundation
import Observation
import SwiftUI

/// Every tool has a permanent storage key, and two surfaces delivered to the shell.
/// A module owns its settings, background work and cleanup. Only the host owns windows.
public struct ToolDescriptor: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let symbol: String
    public let pinByDefault: Bool
    /// Opt into launch and termination notifications for these app bundle identifiers.
    public let observedApplications: Set<String>
    public init(
        id: String, name: String, symbol: String, pinByDefault: Bool = true,
        observedApplications: Set<String> = []
    ) {
        precondition(!id.isEmpty && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" })
        self.id = id
        self.name = name
        self.symbol = symbol
        self.pinByDefault = pinByDefault
        self.observedApplications = observedApplications
    }
}

public enum ToolHealth: String, Sendable, Codable {
    case active, standby, paused, needsAttention, inactive
}

public struct ToolSummary: Equatable, Sendable {
    public let health: ToolHealth
    public let label: String
    public init(_ health: ToolHealth, _ label: String) {
        self.health = health
        self.label = label
    }
}

public enum RefreshReason: Sendable {
    case manual, wake, presentation, systemChange
}

@MainActor
public protocol ToolboxModule: AnyObject, Observable {
    var descriptor: ToolDescriptor { get }
    var summary: ToolSummary { get }
    var isEnabled: Bool { get }
    func setEnabled(_ value: Bool)
    func start()
    func refresh(_ reason: RefreshReason)
    func stop() async
    func quickView() -> AnyView
    /// Adjacent compact controls can share a row without changing the user's order.
    var pairsInQuickPanel: Bool { get }
    /// A short, actionable alert for pinned tools, visible even when their card is scrolled away.
    func quickAlert() -> AnyView?
    func detailView() -> AnyView
}

extension ToolboxModule {
    public var pairsInQuickPanel: Bool { false }
    public func refresh(_ reason: RefreshReason) {}
    public func stop() async {}
    public func quickAlert() -> AnyView? { nil }
}

@MainActor
public struct ToolRegistration {
    public let descriptor: ToolDescriptor
    public let build: (ToolContext) -> any ToolboxModule
    public init(_ descriptor: ToolDescriptor, build: @escaping (ToolContext) -> any ToolboxModule) {
        self.descriptor = descriptor
        self.build = build
    }
}

/// Modules never need to reach into the application delegate or hold a window.
@MainActor
public struct ToolContext {
    public let descriptor: ToolDescriptor
    public let storage: SettingsStore
    public let directory: URL
    private let journal: ActivityJournal
    private let present: (String) -> Void
    public init(
        descriptor: ToolDescriptor, root: URL, journal: ActivityJournal,
        present: @escaping (String) -> Void
    ) {
        self.descriptor = descriptor
        let folder = root.appendingPathComponent("Tools").appendingPathComponent(descriptor.id)
        self.directory = folder
        self.storage = SettingsStore(file: folder.appendingPathComponent("preferences.json"))
        self.journal = journal
        self.present = present
    }
    public func record(_ message: String, kind: Activity.Kind = .info) {
        journal.append(source: descriptor.id, title: descriptor.name, message: message, kind: kind)
    }
    public func openDetails() { present(descriptor.id) }
}

@MainActor
@Observable
public final class ToolRegistry {
    public let modules: [any ToolboxModule]
    private let layoutStore: SettingsStore
    private(set) public var layout: ToolLayout
    private var running = false
    private let journal: ActivityJournal

    public init(
        registrations: [ToolRegistration], root: URL, journal: ActivityJournal,
        present: @escaping (String) -> Void
    ) {
        let descriptors = registrations.map(\.descriptor)
        precondition(Set(descriptors.map(\.id)).count == descriptors.count, "Duplicate module identifier")
        self.journal = journal
        self.modules = registrations.map { spec in
            let module = spec.build(
                ToolContext(descriptor: spec.descriptor, root: root, journal: journal, present: present))
            precondition(module.descriptor.id == spec.descriptor.id)
            return module
        }
        let store = SettingsStore(file: root.appendingPathComponent("layout.json"))
        self.layoutStore = store
        var saved = store.read(ToolLayout.self) ?? ToolLayout()
        saved.merge(descriptors)
        self.layout = saved
    }

    public func module(_ id: String) -> (any ToolboxModule)? {
        modules.first(where: { $0.descriptor.id == id })
    }
    public var quickModules: [any ToolboxModule] {
        layout.visible.compactMap { self.module($0) }
    }
    public var quickAlert: AnyView? {
        for module in quickModules {
            if let alert = module.quickAlert() { return alert }
        }
        return nil
    }
    public var orderedModules: [any ToolboxModule] {
        layout.order.compactMap { self.module($0) }
    }
    public func setPinned(_ id: String, _ pinned: Bool) {
        layout.show(id, pinned)
        persist()
    }
    public func move(_ id: String, by direction: Int) {
        layout.shift(id, by: direction)
        persist()
    }
    public func move(from source: IndexSet, to destination: Int) {
        layout.move(from: source, to: destination)
        persist()
    }
    private func persist() {
        do { try layoutStore.write(layout) } catch {
            journal.append(message: "未能保存菜单栏排列，请检查可用磁盘空间。", kind: .warning)
        }
    }
    public func start() {
        guard !running else { return }
        running = true
        for module in modules { module.start() }
    }
    public func refresh(_ reason: RefreshReason, excluding skippedID: String? = nil) {
        guard running else { return }
        for module in modules where module.descriptor.id != skippedID { module.refresh(reason) }
    }
    public func applicationChanged(_ bundle: String) {
        guard running else { return }
        for module in modules where module.descriptor.observedApplications.contains(bundle) {
            module.refresh(.systemChange)
        }
    }
    public func stop() async {
        guard running else { return }
        running = false
        for module in modules.reversed() { await module.stop() }
    }
}
