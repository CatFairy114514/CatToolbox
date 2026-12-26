import Darwin
import Foundation
import Testing

@testable import CatToolbox

@Test func dashboardAggregatesAllCoresAndRejectsTruncatedData() {
    let words: [integer_t] = [3, 5, 20, 2, 4, 8, 30, 1]
    words.withUnsafeBufferPointer { sample in
        let combined = DashboardReader.processorTotals(sample, cores: 2)
        #expect(combined == ProcessorTicks(user: 7, system: 13, idle: 50, nice: 3))
        #expect(DashboardReader.processorTotals(sample, cores: 0) == nil)
        #expect(DashboardReader.processorTotals(sample, cores: 1) == nil)
        let partial = UnsafeBufferPointer(rebasing: sample.dropLast())
        #expect(DashboardReader.processorTotals(partial, cores: 2) == nil)
    }
    let wrapped: [integer_t] = [-1, 0, 0, 0, 1, 0, 100, -1]
    wrapped.withUnsafeBufferPointer { sample in
        #expect(
            DashboardReader.processorTotals(sample, cores: 2)
                == ProcessorTicks(user: 0, system: 0, idle: 100, nice: .max))
    }
}

@Test func dashboardProcessorUtilizationAndResets() {
    let base = ProcessorTicks(user: 15, system: 25, idle: 50, nice: 10)
    let next = ProcessorTicks(user: 35, system: 28, idle: 125, nice: 12)
    #expect(next.utilization(since: base) == 0.25)
    #expect(base.utilization(since: base) == nil)
    #expect(base.utilization(since: next) == nil)
    let origin = ProcessorTicks(user: 0, system: 0, idle: 0, nice: 0)
    let peak = ProcessorTicks(user: .max, system: .max, idle: .max, nice: .max)
    #expect(peak.utilization(since: origin) == 0.75)
    #expect(ProcessorTicks(user: 0, system: 0, idle: 18, nice: 0).utilization(since: origin) == 0)
    #expect(DashboardCapacity(used: 10, total: 0) == nil)
    #expect(DashboardCapacity(used: -1, total: 25) == nil)
    #expect(DashboardCapacity(used: 72, total: 25) == nil)
    #expect(DashboardCapacity(used: 25, total: 100)?.available == 75)
}

@Test func dashboardNetworkRatesUseTimeAndStableInterfaces() {
    let old: TrafficCounters.Interfaces = [
        2: .init(received: 15_000_000_000, sent: 20), 4: .init(received: 5, sent: 10),
    ]
    var next: TrafficCounters.Interfaces = [
        2: .init(received: 15_000_000_500, sent: 70), 4: .init(received: 105, sent: 260),
    ]
    #expect(TransferRate.between(old, next, elapsed: 1.5) == TransferRate(download: 400, upload: 200))
    #expect(TransferRate.between(old, old, elapsed: 2) == TransferRate(download: 0, upload: 0))
    #expect(TransferRate.between(old, next, elapsed: 0) == nil)
    #expect(TransferRate.between(old, next, elapsed: .infinity) == nil)
    #expect(TransferRate.between(old, next, elapsed: .nan) == nil)
    #expect(TransferRate.between([:], [:], elapsed: 2) == nil)
    next[4] = .init(received: 105, sent: 0)
    #expect(TransferRate.between(old, next, elapsed: 2) == nil)
    next[4] = nil
    #expect(TransferRate.between(old, next, elapsed: 2) == nil)
    next[5] = .init(received: 300, sent: 20)
    #expect(TransferRate.between(old, next, elapsed: 2) == nil)
}

@Test func dashboardInterfaceBufferRejectsTruncationAndIgnoresVirtualLinks() {
    let active = IFF_UP | IFF_RUNNING
    func row(_ index: UInt16, flags: Int32) -> Data {
        var message = if_msghdr2()
        message.ifm_msglen = UInt16(MemoryLayout<if_msghdr2>.size)
        message.ifm_type = UInt8(RTM_IFINFO2)
        message.ifm_index = index
        message.ifm_flags = flags
        message.ifm_data.ifi_ibytes = 9_000_000_000
        message.ifm_data.ifi_obytes = 12_000_000_000
        return withUnsafeBytes(of: &message) { Data($0) }
    }
    func parse(_ data: Data) -> TrafficCounters.Interfaces? {
        data.withUnsafeBytes { DashboardReader.parseInterfaces($0) { $0 < 10 } }
    }
    var buffer = Data([5, 0, 0, 0, 0])  // unknown message, next row deliberately unaligned
    buffer += row(1, flags: active | IFF_LOOPBACK)
    buffer += row(2, flags: IFF_UP)
    buffer += row(3, flags: active)
    buffer += row(14, flags: active)
    #expect(parse(buffer) == [3: .init(received: 9_000_000_000, sent: 12_000_000_000)])
    #expect(parse(buffer.dropLast(1)) == nil)
    #expect(parse(Data([4, 0, 0, UInt8(RTM_IFINFO2)])) == nil)
    #expect(parse(Data([0, 0, 0, 0])) == nil)
    #expect(parse(Data([1, 1])) == nil)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["CAT_TEST_DASHBOARD"] == "1"))
func dashboardReadsLocalCounters() async throws {
    let first = await DashboardReader.capture()
    try await Task.sleep(for: .milliseconds(650))
    let second = await DashboardReader.capture()
    var history = DashboardHistory()
    history.add(first, interval: 2)
    history.add(second, interval: 2)
    let point = try #require(history.points.last)
    let cpu = try #require(point.cpu)
    let memory = try #require(point.memory)
    let disk = try #require(point.disk)
    let swap = try #require(point.swap)
    let interfaces = try #require(second.traffic)
    #expect((0...1).contains(cpu))
    #expect(memory.total == ProcessInfo.processInfo.physicalMemory)
    #expect(memory.used > 0 && disk.total > 0 && swap >= 0)
    let detail = point.detail
    let sum = try #require(detail.processor)
    #expect(abs(sum.user + sum.system - cpu) < 0.00001)
    #expect(abs(cpu + sum.idle - 1) < 0.00001)
    #expect(detail.cores.count == ProcessInfo.processInfo.processorCount)
    #expect(detail.cores.compactMap { $0 }.allSatisfy { (0...1).contains($0) })
    let ram = try #require(detail.memory)
    #expect(ram.capacity == memory && ram.wired + ram.compressed + ram.anonymous == memory.used)
    let speed = try #require(detail.io)
    #expect(speed.read >= 0 && speed.write >= 0)
    print("CPU cores", detail.cores.count, "RAM breakdown OK, disk read/write", Int(speed.read), Int(speed.write))
    let check = try ResourceReader.disk().get()
    #expect(abs(check - disk.available) < 128 * 1_048_576)
    if !interfaces.isEmpty, first.traffic?.keys == interfaces.keys {
        let rate = try #require(point.rate)
        #expect(rate.download >= 0 && rate.upload >= 0)
        #expect(detail.interfaces.count == interfaces.count)
        let download = detail.interfaces.values.reduce(0.0) { $0 + $1.download }
        let upload = detail.interfaces.values.reduce(0.0) { $0 + $1.upload }
        #expect(abs(download - rate.download) < 0.001)
        #expect(abs(upload - rate.upload) < 0.001)
        print("Dashboard bytes/s down", Int(rate.download), "up", Int(rate.upload))
    }
    print(
        "Dashboard CPU", Int(cpu * 100), "memory", memory.used, "/", memory.total,
        "swap", swap, "free", disk.available, "/", disk.total, "interfaces", interfaces.count)
}
