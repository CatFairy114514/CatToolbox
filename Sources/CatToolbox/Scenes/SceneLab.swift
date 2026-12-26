#if DEBUG
    import AppKit
    import Darwin
    import ToolboxKit

    /// Read live counters in an otherwise isolated preview process. Never execute a
    /// display command, request permission, write power settings or contact UU.
    @MainActor enum SceneLab {
        @MainActor private final class Sink: SceneNotifying {
            func permission() async -> WatchPermission { .denied }
            func request() async -> WatchPermission { .denied }
            func post(identifier: String, thread: String, title: String, body: String) async throws {
                throw SampleIssue.unsupported
            }
        }

        private struct Reading {
            let time = ContinuousClock.now
            var cpu: Double
            var stats = rusage_info_v6()
            init() throws {
                var usage = rusage()
                guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw SampleIssue.unsupported }
                cpu =
                    Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                    + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
                let status = withUnsafeMutablePointer(to: &stats) {
                    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                        proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
                    }
                }
                guard status == 0 else { throw SampleIssue.unsupported }
            }

            func report(from start: Self, name: String) {
                let dt = start.time.duration(to: time).sceneSeconds
                let nj = stats.ri_energy_nj &- start.stats.ri_energy_nj
                print(
                    name, "duration", dt, "CPU %", 100 * (cpu - start.cpu) / dt,
                    "footprint MiB", Double(stats.ri_phys_footprint) / 1_048_576,
                    "footprint delta KiB",
                    (Double(stats.ri_phys_footprint) - Double(start.stats.ri_phys_footprint)) / 1024,
                    "idle wakes", stats.ri_pkg_idle_wkups &- start.stats.ri_pkg_idle_wkups,
                    "interrupt wakes", stats.ri_interrupt_wkups &- start.stats.ri_interrupt_wkups,
                    "process energy nJ", nj, "written bytes",
                    stats.ri_diskio_byteswritten &- start.stats.ri_diskio_byteswritten)
            }
        }

        private static var interrupted: SceneTool?

        /// The first preview process deliberately exits without stop(), just as a
        /// crash would. The second process sees only the isolated receipt.
        static func interruptOrRecover(_ folder: URL) async throws {
            guard folder.lastPathComponent.hasPrefix("scene-interruption.") else { throw SampleIssue.denied }
            let root = folder.appendingPathComponent("fixture")
            let context = ToolContext(
                descriptor: SceneTool.info, root: root, journal: ActivityJournal(directory: root),
                present: { _ in })
            let file = context.directory.appendingPathComponent("recovery.json")
            let restoring = FileManager.default.fileExists(atPath: file.path)
            let io = SceneSettingsIO(read: SceneSettingsIO.system.read, change: { _ in .denied })
            let display = SceneDisplayIO(remoteSafe: { false }, send: { false })
            let tool = SceneTool(
                context: context, environment: .init(settings: io, screen: display, notifications: Sink()))
            tool.start()
            if !restoring {
                guard SceneSensors.power().source == .ac else { throw SampleIssue.unsupported }
                tool.setEnabled(true)
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(6))
            while (tool.phase != .idle || tool.recovery.writing) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            if restoring {
                guard !tool.isEnabled, !tool.needsRecovery, !FileManager.default.fileExists(atPath: file.path)
                else { throw SampleIssue.temporary }
                await tool.stop()
                print("second process reconciled receipt, no reactivation OK")
            } else {
                guard tool.holding, let record = tool.recovery.receipt,
                    record.acLowPower == .untouched || record.acLowPower == .relinquished,
                    FileManager.default.fileExists(atPath: file.path)
                else { throw SampleIssue.temporary }
                interrupted = tool
                print("first process leaving verified hold and receipt, skipping stop OK")
            }
        }

        static func measure() async throws {
            let root = URL.temporaryDirectory.appendingPathComponent("scene-lab-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let context = ToolContext(
                descriptor: SceneTool.info, root: root, journal: ActivityJournal(directory: root),
                present: { _ in })
            let io = SceneSettingsIO(read: SceneSettingsIO.system.read, change: { _ in .denied })
            let display = SceneDisplayIO(remoteSafe: { false }, send: { false })
            let environment = SceneEnvironment(settings: io, screen: display, notifications: Sink())
            let tool = SceneTool(context: context, environment: environment)
            let baseline = await io.read()
            let hold = environment.hold
            defer { _ = hold.release() }
            guard baseline != nil, SceneSensors.power().source == .ac else { throw SampleIssue.unsupported }
            tool.start()
            let idle = try Reading()
            try await Task.sleep(for: .seconds(15))
            try Reading().report(from: idle, name: "off")
            tool.setEnabled(true)
            try await Task.sleep(for: .seconds(3))
            guard tool.holding, tool.isEnabled, !tool.slowPowerEvents, tool.monitor.interval == 60,
                let first = tool.monitor.updated
            else { throw SampleIssue.temporary }
            print(
                "active", tool.power.source.rawValue, tool.power.level, tool.power.charge.rawValue,
                tool.network.outlet, tool.cableLabel, "address", tool.network.address != nil,
                "idle readable", display.read().idle != nil, "thermal", tool.monitor.metrics.heat,
                "memory", tool.monitor.metrics.pressure.rawValue)
            let start = try Reading()
            try await Task.sleep(for: .seconds(305))
            try Reading().report(from: start, name: "background")
            guard let last = tool.monitor.updated, last > first, tool.holding else { throw SampleIssue.temporary }
            tool.visible(detail: true, quick: false)
            let visible = try Reading()
            try await Task.sleep(for: .seconds(22))
            try Reading().report(from: visible, name: "detail sampling")
            guard tool.monitor.cpu != nil && tool.monitor.metrics.memory != nil else {
                throw SampleIssue.temporary
            }
            tool.visible(detail: false, quick: false)
            guard tool.monitor.interval == 60, tool.holding else { throw SampleIssue.temporary }
            await tool.stop()
            let after = await io.read()
            guard !tool.holding, !tool.recovery.pending, after == baseline else { throw SampleIssue.temporary }
            print("scene lab stopped, power policies unchanged OK")
        }
    }
#endif
