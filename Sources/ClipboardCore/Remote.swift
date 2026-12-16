import Foundation

public enum Connection: String, Equatable, Sendable {
    case idle, active, unknown
}

public struct RemoteState: Equatable, Sendable {
    public var outbound: Connection
    public var inbound: Connection
    public var installed: Bool
    public var running: Bool

    public init(
        outbound: Connection = .idle, inbound: Connection = .idle, installed: Bool = true, running: Bool = true
    ) {
        self.outbound = outbound
        self.inbound = inbound
        self.installed = installed
        self.running = running
    }
    public static let unknown = RemoteState(outbound: .unknown, inbound: .unknown)
    public var inSession: Bool { inbound == .active || outbound == .active }
    public var uncertain: Bool { inbound == .unknown || outbound == .unknown }
}
