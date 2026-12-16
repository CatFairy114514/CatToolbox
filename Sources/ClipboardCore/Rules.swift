import Foundation

public struct SwitchRules: Codable, Equatable, Sendable {
    public var enabled = true
    public var whenControlling = true
    public var whenControlled = true
    public var checkEvery = 3
    /// Seconds of confirmed idle, not the number of checks.
    public var recoveryDelay = 3

    public init() {}
    public mutating func validate() {
        if ![2, 3, 5, 10].contains(checkEvery) { checkEvery = 3 }
        if ![0, 3, 6, 15, 30].contains(recoveryDelay) { recoveryDelay = 3 }
        if !whenControlling && !whenControlled { enabled = false }
    }

    public func matches(_ state: RemoteState) -> Bool {
        enabled
            && ((whenControlling && state.outbound == .active) || (whenControlled && state.inbound == .active))
    }
    public func uncertain(_ state: RemoteState) -> Bool {
        enabled
            && ((whenControlling && state.outbound == .unknown) || (whenControlled && state.inbound == .unknown))
    }
}

public enum ManualPause: Codable, Sendable, Equatable {
    case none
    case until(Date)
    case indefinite

    public func active(at date: Date) -> Bool {
        switch self {
        case .none: false
        case .indefinite: true
        case .until(let end): end > date
        }
    }
    public var deadline: Date? {
        if case .until(let date) = self { return date }
        return nil
    }
}

/// An unknown sensor must not cause either a new automatic pause or an accidental resume.
public enum SwitchDecision: Equatable, Sendable {
    case normal
    case automatic
    case manual
    case coolingDown(Date)
    case waiting

    var needsPause: Bool { self == .automatic || self == .manual }
}

public struct RuleState: Sendable {
    private var recentlyRemote = false
    private var idleSince: Date?
    public init() {}
    public mutating func recoverOwnedPause() {
        recentlyRemote = true
        idleSince = nil
    }
    public mutating func evaluate(rules: SwitchRules, remote: RemoteState, hold: ManualPause, at date: Date)
        -> SwitchDecision
    {
        let isRemote = rules.matches(remote)
        let unknown = rules.uncertain(remote)
        if !rules.enabled {
            recentlyRemote = false
            idleSince = nil
        }
        if isRemote {
            recentlyRemote = true
            idleSince = nil
        } else if unknown {
            idleSince = nil
        } else if recentlyRemote {
            let start = min(idleSince ?? date, date)
            idleSince = start
            if date.timeIntervalSince(start) >= Double(rules.recoveryDelay) {
                recentlyRemote = false
                idleSince = nil
            }
        }
        if hold.active(at: date) { return .manual }
        if isRemote { return .automatic }
        if unknown { return .waiting }
        if let start = idleSince, recentlyRemote {
            return .coolingDown(start.addingTimeInterval(Double(rules.recoveryDelay)))
        }
        return .normal
    }
}

public struct Link: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let device: String
    public let revision: Int
    public let enabled: Bool
    public let online: Bool
    public let textSync: Bool
    public init(id: String, device: String, revision: Int, enabled: Bool, online: Bool, textSync: Bool = true) {
        self.id = id
        self.device = device
        self.revision = revision
        self.enabled = enabled
        self.online = online
        self.textSync = textSync
    }
}

public enum BridgeIssue: Error, Equatable, Sendable {
    case unicMissing, unicNotRunning, invalidResult, unavailable, writeFailed
    case differentOwner, missingLink, unknownTarget, multipleTargets, timedOut
    case busy, changedByUser, chooseAfterResume, externalPause, badStorage
    case noChange
}

public struct SyncConfiguration: Equatable, Sendable {
    public var enabled: Bool
    public var automatic: Bool
    public init(enabled: Bool = true, automatic: Bool = true) {
        self.enabled = enabled
        self.automatic = automatic
    }
}

public struct BridgeReport: Equatable, Sendable {
    public var remote: RemoteState = .unknown
    public var decision: SwitchDecision = .normal
    public var hold: ManualPause = .none
    public var choices: [Link] = []
    public var selectedID: String?
    public var global = SyncConfiguration()
    public var owned = false
    public var issue: BridgeIssue?
    public var lastCheck: Date?
    public var events: [BridgeEvent] = []
    public var selected: Link? { choices.first(where: { $0.id == selectedID }) }
    public init() {}
}

public enum BridgeEvent: Equatable, Sendable {
    case pausedAutomatically, pausedManually, resumed, preserved, targetChanged
    case manualUpdated, manualEnded, detecting, holdExpired, attached
}

public enum UserAction: Equatable, Sendable {
    case update
    case select(String)
    case pause(ManualPause)
}

public enum ProcessState: Sendable {
    case running, stopped, missing
}
