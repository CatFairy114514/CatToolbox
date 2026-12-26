import Foundation
import Security
import SystemConfiguration

/// One serialized scope per NetworkTool, shared by the detail page and quick actions.
/// It never leaves this process. Do not retry after cancellation or an authorization failure.
actor LineAuthorization<Session> {
    private let create: @Sendable () throws -> Session
    private var current: Session?

    init(create: @escaping @Sendable () throws -> Session) { self.create = create }

    func use<Value: Sendable>(_ body: @Sendable (Session) throws -> Value) throws -> Value {
        guard !Task.isCancelled else { throw LineIssue.cancelled }
        do {
            let session = try current ?? create()
            current = session
            return try body(session)
        } catch let issue as LineIssue where [.locked, .changed, .backup, .unsupported].contains(issue) {
            // No preferences were staged. A transient configuration conflict should
            // not discard a still-valid grant.
            throw issue
        } catch {
            // A denied or unusable session must not block the next explicit request.
            // Discard any pending SCPreferences edits as well.
            current = nil
            throw error
        }
    }

    func clear() { current = nil }
}

/// Keep the AuthorizationRef alive for the lifetime of its SCPreferences session.
/// Authorization Services still decides when authentication is required.
final class LineGrant {
    private let authorization: AuthorizationRef
    private var session: SCPreferences?

    init() throws {
        var token: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &token) == errAuthorizationSuccess, let token else {
            throw LineIssue.authorization
        }
        authorization = token
    }

    func preferences() throws -> SCPreferences {
        if let session {
            SCPreferencesSynchronize(session)
            return session
        }
        guard let prefs = SCPreferencesCreateWithAuthorization(nil, LineInventory.client, nil, authorization)
        else { throw LineIssue.authorization }
        session = prefs
        return prefs
    }

    deinit {
        session = nil
        AuthorizationFree(authorization, [])
    }
}
