import Darwin
import Foundation
import Testing

@testable import CatToolbox

struct ResourceReaderTests {
    @Test func zombieCheckRequiresAFullMatchingKernelRecord() {
        var info = kinfo_proc()
        info.kp_proc.p_pid = 91
        let size = MemoryLayout<kinfo_proc>.stride
        #expect(!ResourceReader.confirmsExit(info, size: size, pid: 91))
        info.kp_proc.p_stat = Int8(SZOMB)
        #expect(ResourceReader.confirmsExit(info, size: size, pid: 91))
        #expect(!ResourceReader.confirmsExit(info, size: size - 1, pid: 91))
        #expect(!ResourceReader.confirmsExit(info, size: size, pid: 92))
        #expect(!ResourceReader.isZombie(getpid()))
        #expect(!ResourceReader.isZombie(-1))
    }

    @Test func missingProcessAndUnknownFailuresRemainDistinct() {
        #expect(SampleIssue(ESRCH) == .exited)
        #expect(SampleIssue(EPERM) == .denied)
        #expect(SampleIssue(EACCES) == .denied)
        #expect(SampleIssue(ENOTSUP) == .unsupported)
        #expect(SampleIssue(EAGAIN) == .temporary)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_RESOURCES"] == "1"))
    func liveLongExecutableBasenameIsNotTruncated() throws {
        // A harmless, temporary copy of the system sleep utility. No watched service is launched.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for size in [15, 31, 48] {
            let name = "CatTest" + String(repeating: "x", count: size - 7)
            let file = folder.appendingPathComponent(name)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: file)
            let child = Process()
            child.executableURL = file
            child.arguments = ["0.35"]
            try child.run()
            defer { child.waitUntilExit() }
            let pid = child.processIdentifier
            var buffer = [UInt8](repeating: 0, count: 4096)
            #expect(ResourceReader.processName(pid, buffer: &buffer) == name)
            let found = try ResourceReader.processes().get().first { $0.pid == pid }
            #expect(found?.name == name)
            #expect(found?.id != nil && found?.footprint != nil)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_RESOURCES"] == "1"))
    func liveMeterMatchesOperatingSystemTypes() async throws {
        let sample = await ResourceSampler().read()
        let disk = try sample.disk.get()
        let swap = try sample.swap.get()
        let rows = try sample.processes.get()
        let own = try #require(rows.first { $0.pid == getpid() })
        #expect(own.id?.start == (try? ResourceReader.usage(getpid()).get().ri_proc_start_abstime))
        #expect((own.footprint ?? 0) > 0)
        #expect(rows.count == Set(rows.map(\.pid)).count)
        #expect(disk >= 0 && swap >= 0)
        print(
            "Data volume bytes", disk, "swap used", swap, "readable", rows.filter { $0.id != nil }.count, "/",
            rows.count)
    }
}
