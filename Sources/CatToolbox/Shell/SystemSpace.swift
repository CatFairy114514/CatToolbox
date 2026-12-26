import Darwin
import Foundation

enum SampleIssue: String, Codable, Error, Sendable {
    case exited, denied, unsupported, temporary, timeout

    init(_ code: Int32) {
        switch code {
        case ESRCH, ENOENT: self = .exited
        case EPERM, EACCES: self = .denied
        case ENOTSUP, ENOSYS: self = .unsupported
        default: self = .temporary
        }
    }
}

/// Shared local capacity counters. No monitoring policy or process inspection.
enum SystemSpace {
    private static let dataVolume = "/System/Volumes/Data"

    static func dataSpace() -> Result<(available: Int64, total: Int64), SampleIssue> {
        var volume = statfs()
        guard statfs(dataVolume, &volume) == 0 else { return .failure(.temporary) }
        let block = UInt64(volume.f_bsize)
        let (free, freeOverflow) = block.multipliedReportingOverflow(by: volume.f_bavail)
        let (size, sizeOverflow) = block.multipliedReportingOverflow(by: volume.f_blocks)
        guard block > 0, !freeOverflow, !sizeOverflow, let available = Int64(exactly: free),
            let total = Int64(exactly: size), total > 0, available <= total
        else { return .failure(.temporary) }
        return .success((available, total))
    }

    static func swap() -> Result<Int64, SampleIssue> {
        var usage = xsw_usage()
        var size = MemoryLayout.size(ofValue: usage)
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else {
            return .failure(errno == ENOENT ? .unsupported : SampleIssue(errno))
        }
        guard size == MemoryLayout<xsw_usage>.size else { return .failure(.temporary) }
        return usedBytes(usage)
    }

    static func usedBytes(_ usage: xsw_usage) -> Result<Int64, SampleIssue> {
        guard let bytes = Int64(exactly: usage.xsu_used) else {
            return .failure(.temporary)
        }
        return .success(bytes)
    }
}
