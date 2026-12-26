import Foundation
import SystemConfiguration

/// Shared by Authorization Services and the optional signed order service. The
/// system lock covers enumeration, validation, the write and any rollback.
enum LineWriter {
    static func locked(
        _ prefs: SCPreferences,
        body: (NetworkLines, ([String]) throws -> Void, () -> Bool) throws -> Void
    ) throws {
        guard SCPreferencesLock(prefs, false) else { throw systemIssue() }
        defer { SCPreferencesUnlock(prefs) }
        guard !Task.isCancelled else { throw LineIssue.cancelled }
        let current = try LineInventory.read(prefs)
        guard let set = SCNetworkSetCopyCurrent(prefs), SCNetworkSetGetSetID(set) as String? == current.location
        else { throw LineIssue.changed }
        try body(
            current,
            { ids in
                guard current.allows(ids) else { throw LineIssue.changed }
                try stage(ids, in: set)
                guard SCPreferencesCommitChanges(prefs) else { throw systemIssue() }
            }, { SCPreferencesApplyChanges(prefs) })
    }

    static func perform(
        _ order: [String], original: [String], commit: ([String]) throws -> Void,
        apply: () -> Bool
    ) throws {
        guard !Task.isCancelled else { throw LineIssue.cancelled }
        try commit(order)
        if !apply() {
            do { try commit(original) } catch { throw LineIssue.apply }
            guard apply() else { throw LineIssue.apply }
            throw LineIssue.reverted
        }
    }

    static func stage(_ ids: [String], in set: SCNetworkSet) throws {
        guard SCNetworkSetSetServiceOrder(set, ids as CFArray),
            SCNetworkSetGetServiceOrder(set) as? [String] == ids
        else { throw systemIssue() }
    }

    private static func systemIssue() -> LineIssue {
        switch Int(SCError()) {
        case kSCStatusAccessError: .authorization
        case kSCStatusPrefsBusy: .locked
        case kSCStatusStale: .changed
        default: .save
        }
    }
}
