import Foundation

extension DashboardModel {
    static func make(mock: String?) -> DashboardModel {
        #if DEBUG
            if let mock { return fixture(mock) }
        #endif
        return DashboardModel(read: mock == nil ? DashboardReader.capture : nil)
    }

    #if DEBUG
        private static func fixture(_ name: String) -> DashboardModel {
            var history = DashboardHistory()
            if name == "dashboard-empty" { return DashboardModel(read: nil) }
            let limited = name == "dashboard-limited"
            let date = Date(timeIntervalSince1970: 1_800_003_600)
            let downloads = [
                1.3, 1.7, 1.5, 2.1, 4.2, 4.7, 3.9, 5.0, 3.1, 2.3, 2.8, 2.4, 1.9, 2.6, 2.8, 5.9,
                7.8, 6.4, 6.1, 4.5, 3.2, 3.6, 2.1, 1.8, 2.7, 2.2, 2.8, 4.0, 6.2, 4.6, 5.35,
            ]
            var received: UInt64 = 0
            var sent: UInt64 = 0
            var user: UInt32 = 0
            var idle: UInt32 = 0
            var system: UInt32 = 0
            var coreTicks = Array(repeating: UInt32(0), count: 10)
            var reads: UInt64 = 0
            var writes: UInt64 = 0
            for i in 0...450 {
                let index = (i + 14) % downloads.count
                let load = downloads[index]
                let work = i == 450 ? 24 : UInt32(6 + load * 5)
                system += work / 4
                user += work - work / 4
                let cores = (0..<10).map { core -> ProcessorTicks in
                    let bias = [8, -5, 7, -9, 13, -4, 5, -7, 4, -12][core]
                    let activity = max(0, min(100, Int(work) + bias + Int(3 * sin(Double(i + core) / 3))))
                    coreTicks[core] += UInt32(activity)
                    return ProcessorTicks(
                        user: coreTicks[core], system: 0,
                        idle: UInt32((i + 1) * 100) - coreTicks[core], nice: 0)
                }
                reads += UInt64(load * 4_300_000)
                writes += UInt64(downloads[(index + 9) % downloads.count] * 2_400_000)
                idle += 100 - work
                received += UInt64(load * 2_000_000)
                let upload = 0.24 + downloads[(index + 4) % downloads.count] * 0.25
                sent += UInt64(upload * 2_000_000)
                let ram = 10.25 + sin(Double(i - 300) / 4) * 0.55 + load * 0.12
                let seconds = Double((i - 450) * 2)
                let wired: Int64 = 2_684_354_560
                let compressed = Int64((1.4 + sin(Double(i) / 5) * 0.24) * 1_073_741_824)
                let breakdown = MemoryBreakdown(
                    anonymousPages: Int64(ram * 1_073_741_824) - wired - compressed,
                    wiredPages: wired, compressedPages: compressed, page: 1, total: 16 * 1_073_741_824)
                let adapter = InterfaceLabel(device: "en0", kind: "Wi-Fi")
                let cable = InterfaceLabel(device: "en5", kind: "以太网")
                let wifi = TrafficCounters(received: received / 4, sent: sent / 4)
                let ethernet = TrafficCounters(received: received - wifi.received, sent: sent - wifi.sent)
                let snapshot = DashboardSnapshot(
                    date: date.addingTimeInterval(seconds), uptime: 194_440 + seconds,
                    ticks: limited ? nil : ProcessorTicks(user: user, system: system, idle: idle, nice: 0),
                    memory: breakdown?.capacity,
                    swap: limited ? nil : 768 * 1_048_576,
                    disk: limited ? nil : .init(used: 192_400_000_000, total: 245_100_000_000),
                    traffic: limited ? nil : [2: wifi, 4: ethernet],
                    detail: limited
                        ? .init()
                        : .init(
                            cores: cores, memory: breakdown, pressure: .normal, heat: "正常",
                            storage: [1: .init(read: reads, written: writes)], names: [2: adapter, 4: cable],
                            graphics: .init(
                                usage: 0.28 + 0.18 * sin(Double(i) / 4) + load * 0.027,
                                renderer: 0.2 + 0.018 * load, tiler: 0.12 + 0.02 * load, cores: 8)))
                history.add(snapshot, interval: 2)
            }
            let model = DashboardModel(read: nil, history: history)
            if !limited {
                let sampleNames = [
                    "视频转码", "WindowServer", "java", "Safari", "UURemoteServer", "Finder",
                    "预览", "音乐", "CatToolbox", "系统设置",
                ]
                let tasks = sampleNames.enumerated().map { i, label -> MonitorProcess in
                    let id = ProcessID(pid: Int32(i + 1), start: 42)
                    let base = ProcessCounter(id: id, ticks: 10, footprint: 0)
                    let bytes = [830, 451, 2234, 1380, 142, 384, 239, 205, 58, 195][i]
                    let sample = ProcessCounter(
                        id: id, ticks: [1461, 365, 140, 129, 66, 41, 35, 23, 19, 18][i],
                        footprint: Int64(bytes) * 1_048_576, read: UInt64(bytes) * 414,
                        written: UInt64(i) * 100_000)
                    var task = MonitorProcess(sample, previous: base, elapsed: 1000, seconds: 1)
                    task.name = label
                    return task
                }
                model.useFixtureMachine(
                    MachineStatus(
                        hardware: .init(
                            chip: "Apple M4", system: "macOS 27.3", logical: 10, performance: 4, efficiency: 6,
                            product: "MacBook Air (13-inch, M4, 2025)"),
                        power: .init(
                            source: .ac, percent: 80, charge: .idle, lowPower: false, globalSleepDisabled: true),
                        cycles: 74,
                        display: .init(
                            builtIn: false, online: 1, pixels: "3840 × 2160", logical: "1920 × 1080", hertz: 60),
                        load: [2.49, 2.12, 1.83], route: "en5",
                        processes: .init(total: 622, readable: 413, leaders: tasks)))
            }
            if name == "dashboard-paused" { model.togglePause() }
            return model
        }
    #endif
}
