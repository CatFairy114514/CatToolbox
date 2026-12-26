import Foundation

/// An absent override leaves the user's policy in control. Profiles have stable
/// IDs so future presets and custom profiles can share the same session engine.
struct SceneProfile: Identifiable, Equatable, Codable, Sendable {
    let id: String
    var name: String
    var preventIdleSleep: Bool
    var normalPowerOnAC: Bool
    var displayMinutes: Int?
    var graceMinutes: Int
    var minimumCharge: Int
    var suggestedLimit: Int?

    static let work = Self(
        id: "work", name: "日常工作模式", preventIdleSleep: false, normalPowerOnAC: false,
        displayMinutes: nil, graceMinutes: 0, minimumCharge: 0, suggestedLimit: nil)
    static func server(_ preferences: ScenePreferences) -> Self {
        Self(
            id: "mc", name: "MC 服务器模式", preventIdleSleep: true, normalPowerOnAC: true,
            displayMinutes: preferences.displayMinutes, graceMinutes: preferences.graceMinutes,
            minimumCharge: 20, suggestedLimit: 80)
    }
}

struct ScenePreferences: Codable, Equatable, Sendable {
    static let displayOptions = [1, 3, 5, 10, 15, 30]
    static let graceOptions = [1, 3, 5, 10, 15, 20, 30, 45, 60]
    var displayMinutes = 5
    var graceMinutes = 10

    var validated: Self {
        var copy = self
        if !Self.displayOptions.contains(displayMinutes) { copy.displayMinutes = 5 }
        if !Self.graceOptions.contains(graceMinutes) { copy.graceMinutes = 10 }
        return copy
    }
}

struct ScenePower: Equatable, Sendable {
    enum Source: String, Sendable {
        case ac = "接入电源"
        case battery = "电池供电"
        case unknown = "供电未知"
    }
    enum Charge: String, Sendable {
        case charging = "充电中"
        case full = "已充满"
        case idle = "未充电"
        case discharging = "放电中"
        case unknown = "充电状态未知"
    }
    var source: Source = .unknown
    var percent: Int?
    var charge: Charge = .unknown
    var lowPower: Bool?
    var globalSleepDisabled: Bool?
    var level: String { percent.map { "\($0)%" } ?? "电量未知" }
}

/// Only a confirmed AC session earns an outage budget. Battery noise, a clock
/// correction, or changing the menu after expiry must never grant a new budget.
struct SceneOutage: Equatable, Sendable {
    enum Pause: String, Sendable {
        case waiting = "等待接入电源"
        case unknown = "供电状态未知"
        case low = "电量低于保护线"
        case expired = "断电缓冲已结束"
    }
    enum State: Equatable, Sendable {
        case connected
        case buffer(until: ContinuousClock.Instant)
        case paused(Pause)

        var shouldHold: Bool {
            switch self {
            case .connected, .buffer: true
            case .paused: false
            }
        }
    }

    private(set) var state: State = .paused(.waiting)
    private var lostAt: ContinuousClock.Instant?
    private var exhausted: Pause?
    private var seenAC = false

    mutating func update(_ power: ScenePower, profile: SceneProfile, now: ContinuousClock.Instant) {
        if power.source == .ac {
            seenAC = true
            lostAt = nil
            exhausted = nil
            state = .connected
            return
        }
        guard seenAC else {
            state = .paused(power.source == .unknown ? .unknown : .waiting)
            return
        }
        if lostAt == nil { lostAt = now }
        if case .buffer(let previous) = state, now >= previous { exhausted = .expired }
        let deadline = (lostAt ?? now).advanced(by: .seconds(60 * profile.graceMinutes))
        if exhausted == nil {
            if let percent = power.percent, percent < profile.minimumCharge { exhausted = .low }
            if now >= deadline { exhausted = .expired }
        }
        if let exhausted {
            state = .paused(exhausted)
        } else if power.source == .unknown || power.percent == nil {
            state = .paused(.unknown)
        } else {
            state = .buffer(until: deadline)
        }
    }
}

extension Duration {
    var sceneSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
