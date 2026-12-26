import Foundation
import Security
import ServiceManagement
import os

enum LineServiceState: String, Equatable, Sendable {
    case unavailable, off, approval, enabled
}

enum LineServiceClient {
    private static var service: SMAppService {
        SMAppService.daemon(plistName: LineServiceIdentity.plist)
    }

    static var status: LineServiceState {
        let plist = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchDaemons/")
            .appendingPathComponent(LineServiceIdentity.plist)
        guard Bundle.main.bundleIdentifier == LineServiceIdentity.hostID,
            let owner = Bundle.main.object(forInfoDictionaryKey: "CatNetworkOrderOwner") as? NSNumber,
            owner.uint32Value == geteuid(),
            FileManager.default.isReadableFile(atPath: plist.path),
            FileManager.default.isExecutableFile(
                atPath: Bundle.main.bundleURL
                    .appendingPathComponent("Contents/MacOS/CatNetworkOrder").path)
        else { return .unavailable }
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .approval
        // A newly built signed bundle may have no registration record yet.
        // Offer registration only after verifying the bundled resources above.
        case .notRegistered, .notFound: return .off
        @unknown default: return .unavailable
        }
    }

    /// Verify the signed host (including its launchd plist) and the nested
    /// executable before registration. This check does not launch the service.
    static func verifyBundle() -> Bool {
        let root = Bundle.main.bundleURL
        let executable = root.appendingPathComponent("Contents/MacOS/CatNetworkOrder")
        let plist = root.appendingPathComponent("Contents/Library/LaunchDaemons")
            .appendingPathComponent(LineServiceIdentity.plist)
        var host: SecStaticCode?
        var helper: SecStaticCode?
        var requirement: SecRequirement?
        let strict = SecCSFlags(rawValue: kSecCSStrictValidate)
        guard status != .unavailable, executable.resolvingSymlinksInPath().path == executable.path,
            plist.resolvingSymlinksInPath().path == plist.path,
            let peer = LineServiceIdentity.peerRequirement(service: true),
            SecStaticCodeCreateWithPath(root as CFURL, [], &host) == errSecSuccess, let host,
            SecStaticCodeCheckValidity(host, strict, nil) == errSecSuccess,
            SecRequirementCreateWithString(peer as CFString, [], &requirement) == errSecSuccess, let requirement,
            SecStaticCodeCreateWithPath(executable as CFURL, [], &helper) == errSecSuccess, let helper,
            SecStaticCodeCheckValidity(helper, strict, requirement) == errSecSuccess
        else { return false }
        return true
    }

    /// Registration is only reachable from the user's dedicated Enable button.
    @concurrent static func configure(_ enabled: Bool) async throws {
        guard status != .unavailable else { throw LineIssue.service }
        if enabled {
            guard verifyBundle() else { throw LineIssue.service }
            if status == .off { try service.register() }
        } else if status != .off {
            try await service.unregister()
        }
    }

    @MainActor static func settings() { SMAppService.openSystemSettingsLoginItems() }

    private final class Response: Sendable {
        let pending: OSAllocatedUnfairLock<CheckedContinuation<String?, Never>?>
        init(_ reply: CheckedContinuation<String?, Never>) {
            pending = OSAllocatedUnfairLock(initialState: reply)
        }
        func finish(_ value: String?) {
            let call = pending.withLock { continuation in
                defer { continuation = nil }
                return continuation
            }
            call?.resume(returning: value)
        }
    }

    static func change(_ command: LineCommand) async throws {
        guard !Task.isCancelled else { throw LineIssue.cancelled }
        guard status == .enabled, let check = LineServiceIdentity.peerRequirement(service: true)
        else { throw LineIssue.service }
        let client = NSXPCConnection(machServiceName: LineServiceIdentity.serviceID, options: .privileged)
        client.setCodeSigningRequirement(check)
        try await exchange(command, using: client)
    }

    /// One bounded request. On an interrupted reply never issue a second write or prompt.
    static func exchange(_ command: LineCommand, using client: NSXPCConnection) async throws {
        defer { client.invalidate() }
        let data = try command.encoded()
        client.remoteObjectInterface = NSXPCInterface(with: LineServiceWire.self)
        let result: String? = await withCheckedContinuation { continuation in
            let done = Response(continuation)
            client.interruptionHandler = { done.finish(nil) }
            client.invalidationHandler = { done.finish(nil) }
            client.resume()
            DispatchQueue.global().asyncAfter(deadline: .now() + 8) { done.finish(nil) }
            guard
                let remote = client.remoteObjectProxyWithErrorHandler({ _ in done.finish(nil) })
                    as? LineServiceWire
            else {
                done.finish(nil)
                return
            }
            remote.changeOrder(data) { done.finish($0) }
        }
        guard let result else { throw LineIssue.service }
        guard result == LineServiceIdentity.success else { throw LineIssue(rawValue: result) ?? .service }
    }
}
