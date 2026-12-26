#if DEBUG
    import AppKit

    extension Capture {
        /// Explicit long regression only. The window and tools are isolated, the system counters
        /// are live. Resource readings describe this entire debug process, not the installed app.
        static func checkDashboardRetention() async throws {
            let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let model = DashboardModel()
            model.setInterval(.one)
            model.range = .fifteen
            let host = Host(directory: root, mock: "ready", dashboard: model)
            host.setProcessPrivacy(true)
            let window = MonitorWindow.make(host: host)
            window.setContentSize(NSSize(width: 1440, height: 822))
            defer {
                host.monitorVisible = false
                window.orderOut(nil)
                window.close()
            }
            try presentForLayout(window)
            let start = ProcessInfo.processInfo.systemUptime
            func record(_ phase: String) throws {
                let info = try ResourceReader.usage(getpid()).get()
                var usage = rusage()
                guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw SampleIssue.temporary }
                let cpu =
                    Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                    + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                let text =
                    "\(phase) t=\(elapsed) count=\(model.history.points.count) cpu=\(cpu) "
                    + "footprint=\(info.ri_phys_footprint) rss=\(info.ri_resident_size)\n"
                FileHandle.standardOutput.write(Data(text.utf8))
            }
            try record("initial")
            host.monitorVisible = true
            try await Task.sleep(for: .seconds(2))
            guard let first = model.history.points.first else { throw RenderError.unavailable }
            for _ in 0..<(Int(DashboardHistory.retention) / 15 + 1) {
                try await Task.sleep(for: .seconds(15))
                try record("visible")
                guard model.history.points.count <= DashboardHistory.limit,
                    model.machine?.processes?.leaders.allSatisfy({ $0.name == nil }) != false
                else {
                    throw RenderError.invalidLayout("Unbounded history")
                }
            }
            let points = model.history.points
            guard let oldest = points.first, let latest = points.last, oldest.date > first.date,
                latest.date.timeIntervalSince(oldest.date) <= DashboardHistory.retention,
                latest.date.timeIntervalSince(first.date) > DashboardHistory.retention,
                latest.memory != nil, latest.cpu != nil, latest.disk != nil
            else { throw RenderError.invalidLayout("Retention or live sampling failed") }
            model.togglePause()
            try await Task.sleep(for: .seconds(3))
            try record("paused")
            guard points == model.history.points, !model.sampling else {
                throw RenderError.invalidLayout("Paused data changed")
            }
            model.togglePause()
            let deadline = ContinuousClock.now + .seconds(1)
            while ContinuousClock.now < deadline && (model.priming || model.history.current == nil) {
                try await Task.sleep(for: .milliseconds(20))
            }
            let resumed = model.history.points.filter { $0.uptime > latest.uptime }
            guard resumed.count == 2, resumed.first?.startsSegment == true, resumed.first?.cpu == nil,
                resumed.first?.rate == nil, resumed.last?.startsSegment == false, resumed.last?.cpu != nil
            else { throw RenderError.invalidLayout("Invalid restart") }
            host.monitorVisible = false
            window.orderOut(nil)
            let final = model.history.points
            try await Task.sleep(for: .seconds(3))
            try record("hidden")
            guard final == model.history.points, !model.sampling, model.machine == nil,
                (host.registry.module("resources") as? ResourceWatchTool)?.sampleCount == 0
            else { throw RenderError.invalidLayout("Hidden data changed") }
            print("dashboard live fifteen-minute retention, pause and hidden stop OK")
        }
    }
#endif
