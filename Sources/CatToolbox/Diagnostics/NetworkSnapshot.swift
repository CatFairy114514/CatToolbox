import Foundation
import Network

/// This is the entire campus input to a diagnostic. It contains no account, session or retry capability.
struct NetworkSnapshot: Equatable, Sendable {
    enum CampusAccess: Sendable, Equatable {
        case unapproved, busy, manual, available
    }

    let route: NetworkRoute
    let access: CampusAccess
    let link: CampusLink?
    let interface: NWInterface?

    @concurrent static func capture(_ access: CampusAccess, wifi: NWInterface?) async -> Self {
        Self(
            route: NetworkRoute.current(), access: access,
            link: access == .unapproved ? nil : CampusLink.current(), interface: wifi)
    }

    func campusCheck() async -> CampusCheck {
        switch access {
        case .unapproved: return .noAccess
        case .busy: return .busy
        case .manual: return .manual
        case .available: break
        }
        guard let link else { return .outside }
        guard let interface, interface.type == .wifi, interface.name == link.name,
            !Task.isCancelled
        else { return .unavailable }
        // Only the read-only transport is reachable here. Never enter the login controller.
        let transport = CampusTransport(link: link, interface: interface)
        return .direct(await transport.check())
    }

    func sameConnection(as other: Self) -> Bool {
        route == other.route && link == other.link && interface == other.interface
            && (access == .unapproved) == (other.access == .unapproved)
    }
}
