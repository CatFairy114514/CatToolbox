#if RESOURCE_LAB
    import AppKit
    import Darwin
    import Foundation
    import ToolboxKit

    /// Compiled only by Scripts/measure-resources.sh. The installed app has no lab entry point.
    /// Two independent hosts share the same load. Only this module starts, no live user settings.
    @MainActor
    enum WatchLab {
        @MainActor
        private final class InMemoryNotifications: WatchNotifying {
            var sent: [WatchNotice] = []
            func permission() async -> WatchPermission { .allowed }
            func request() async -> WatchPermission { .denied }
            func deliver(_ notice: WatchNotice) async throws { sent.append(notice) }
        }

        /// The two invocations share only a private fixture directory beside this laboratory bundle.
        /// This path never instantiates the system notifier or reads the installed app's history.
        private static func coldLaunch(restoring: Bool) async throws {
            let parent = Bundle.main.bundleURL.deletingLastPathComponent()
            guard parent.lastPathComponent.hasPrefix("watch-lab.") else { throw SampleIssue.temporary }
            let root = parent.appendingPathComponent("restart-fixture", isDirectory: true)
            if !restoring {
                try FileManager.default.createDirectory(
                    at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            }
            let sink = InMemoryNotifications()
            var destination: String?
            let context = ToolContext(
                descriptor: ResourceWatchTool.info, root: root, journal: ActivityJournal(directory: root)
            ) { destination = $0 }
            let source = WatchSource(
                sample: {
                    ResourceSample(
                        disk: .success(4 * WatchLimits.gb), swap: .success(WatchLimits.gb),
                        processes: .failure(.denied))
                },
                interval: nil, observeSleep: false)
            let tool = ResourceWatchTool(context: context, source: source, notifier: sink)
            let oldID = tool.book.active?.id
            guard tool.isEnabled == restoring, (oldID != nil) == restoring else { throw SampleIssue.temporary }
            tool.start()
            if !restoring {
                tool.setNotifications(true)
                tool.setEnabled(true)
            }
            let end = ContinuousClock.now.advanced(by: .seconds(5))
            while (tool.sampleCount == 0 || (!restoring && sink.sent.isEmpty)) && ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(10))
            }
            try await Task.sleep(for: .milliseconds(100))
            guard let current = tool.book.active, tool.level == .red, tool.point?.windowCount == 1,
                tool.sampleCount == 1, tool.book.items.count == 1, !tool.book.failed,
                tool.settings.notifications && !tool.settingFailed
            else { throw SampleIssue.temporary }
            if restoring {
                guard current.id == oldID, sink.sent.isEmpty else { throw SampleIssue.temporary }
                let router = WatchAlertRouter()
                router.open = { tool.show($0) }
                router.handle(.event(current.id))
                guard tool.page == .detail(current.id), destination == ResourceWatchTool.info.id else {
                    throw SampleIssue.temporary
                }
                tool.setEnabled(false)
                tool.clearHistory()
                guard tool.book.items.isEmpty && !tool.book.failed else { throw SampleIssue.temporary }
                print("Second process restored the same incident; no repeat; route and isolated clear OK")
            } else {
                guard sink.sent.map(\.route) == [.event(current.id)] else { throw SampleIssue.temporary }
                print("First process saved one synthetic incident and one in-memory notification")
            }
            await tool.stop()
        }

        private struct Row: Codable {
            var elapsed: Double
            var footprint: UInt64
            var resident: UInt64
            var cpuSeconds: Double
            var interrupts: UInt64
            var idleWakeups: UInt64
            var written: UInt64
            var samples: Int
            var eventWrites: Int
            var processCoverage: Int
            var diskValid: Bool
            var swapValid: Bool
        }

        private static func capture(_ tool: ResourceWatchTool, start: TimeInterval) throws -> Row {
            let usage = try ResourceReader.usage(getpid()).get()
            var cpu = rusage()
            guard getrusage(RUSAGE_SELF, &cpu) == 0 else { throw SampleIssue.temporary }
            let seconds =
                Double(cpu.ru_utime.tv_sec + cpu.ru_stime.tv_sec)
                + Double(cpu.ru_utime.tv_usec + cpu.ru_stime.tv_usec) / 1e6
            return Row(
                elapsed: ProcessInfo.processInfo.systemUptime - start,
                footprint: usage.ri_phys_footprint, resident: usage.ri_resident_size,
                cpuSeconds: seconds, interrupts: usage.ri_interrupt_wkups,
                idleWakeups: usage.ri_pkg_idle_wkups, written: usage.ri_diskio_byteswritten,
                samples: tool.sampleCount, eventWrites: tool.book.writeAttempts,
                processCoverage: tool.point?.readable ?? 0, diskValid: tool.point?.disk != nil,
                swapValid: tool.point?.swap != nil)
        }

        private static func lifecycle() async throws {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
                "watch-lifecycle-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            func makeHost() throws -> (Host, ResourceWatchTool) {
                let host = Host(directory: folder, mock: "isolated")
                guard let watch = host.registry.module(ResourceWatchTool.info.id) as? ResourceWatchTool else {
                    throw SampleIssue.temporary
                }
                host.destination = .tool(watch.descriptor.id)
                watch.start()
                return (host, watch)
            }
            func window(_ host: Host) -> NSWindow {
                let w = AppDelegate.makeWindow(host: host)
                w.alphaValue = 0
                w.orderBack(nil)
                host.windowVisible = true
                w.contentView?.layoutSubtreeIfNeeded()
                return w
            }
            func wait(_ watch: ResourceWatchTool, count: Int) async throws {
                let end = ContinuousClock.now.advanced(by: .seconds(9))
                while watch.sampleCount < count && ContinuousClock.now < end {
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard watch.sampleCount == count, watch.point?.disk != nil else { throw SampleIssue.temporary }
            }
            let (host, watch) = try makeHost()
            guard !watch.isEnabled && !watch.settings.notifications else { throw SampleIssue.temporary }
            let initial = window(host)
            watch.setEnabled(true)
            try await wait(watch, count: 1)
            initial.close()
            host.windowVisible = false
            try await Task.sleep(for: .seconds(63), clock: .suspending)
            guard !initial.isVisible, watch.sampleCount == 2 else { throw SampleIssue.temporary }
            print("Window closed for 63 seconds; rounds", watch.sampleCount)
            let reopened = window(host)
            try await Task.sleep(for: .milliseconds(500))
            guard watch.isEnabled, watch.sampleCount == 2 else { throw SampleIssue.temporary }
            reopened.close()
            host.windowVisible = false
            watch.prepareForSleep()
            watch.refresh(.wake)
            watch.refresh(.wake)
            try await wait(watch, count: 3)
            guard watch.point?.windowCount == 1 else { throw SampleIssue.temporary }
            print("Window reopened; simulated wake callback pair coalesced; trend reset")
            await watch.stop()
            let (newHost, next) = try makeHost()
            guard next.isEnabled else { throw SampleIssue.temporary }
            try await wait(next, count: 1)
            next.setEnabled(false)
            next.refresh(.manual)
            next.refresh(.wake)
            try await Task.sleep(for: .seconds(63), clock: .suspending)
            guard next.point == nil, next.sampleCount == 1, watch.sampleCount == 3 else {
                throw SampleIssue.temporary
            }
            await next.stop()
            print("Fresh host resumed enabled; no rounds for 63 seconds after disable; stopped host unchanged")
            withExtendedLifetime((host, newHost)) {}
        }

        static func run(_ mode: String) async throws {
            if mode == "first-launch" || mode == "relaunch" {
                try await coldLaunch(restoring: mode == "relaunch")
                return
            }
            if mode == "lifecycle" {
                try await lifecycle()
                return
            }
            if mode == "permission" {
                let permission = await SystemWatchNotifications().permission()
                print("System notification setting:", permission.rawValue)
                return
            }
            let quick = mode == "smoke"
            let enabled = mode == "on" || quick
            guard enabled || mode == "off" else { throw SampleIssue.unsupported }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
                "watch-lab-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let host = Host(directory: folder, mock: "isolated")
            guard let tool = host.registry.module(ResourceWatchTool.info.id) as? ResourceWatchTool,
                host.preview, !host.windowVisible, !host.popoverVisible, !tool.isEnabled
            else { throw SampleIssue.temporary }
            let center = NSWorkspace.shared.notificationCenter
            let token = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
                [weak tool] _ in Task { @MainActor in tool?.refresh(.wake) }
            }
            defer { center.removeObserver(token) }
            // Exercise the same hidden host and start/stop code on both sides of the comparison.
            tool.start()
            tool.setEnabled(enabled)
            _ = try capture(tool, start: ProcessInfo.processInfo.systemUptime)
            try await Task.sleep(for: .seconds(quick ? 1 : 125), clock: .suspending)
            let start = ProcessInfo.processInfo.systemUptime
            let span: Double = quick ? 2 : 1810
            var samples = [Row]()
            samples.reserveCapacity(200)
            repeat {
                let row = try capture(tool, start: start)
                samples.append(row)
                if row.elapsed >= span { break }
                try await Task.sleep(
                    for: .seconds(quick ? 1 : 10), tolerance: .milliseconds(250), clock: .suspending)
            } while !Task.isCancelled
            let valid = !enabled || (tool.sampleCount > 0 && tool.point?.disk != nil)
            await tool.stop()
            guard valid, !host.windowVisible, !host.popoverVisible else { throw SampleIssue.temporary }
            print(String(decoding: try JSONEncoder().encode(samples), as: UTF8.self))
            withExtendedLifetime(host) {}
        }

        static func main(_ mode: String) {
            Task { @MainActor in
                do {
                    try await run(mode)
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("Resource comparison failed: \(error)\n".utf8))
                    exit(1)
                }
            }
            RunLoop.main.run()
        }
    }
#endif
