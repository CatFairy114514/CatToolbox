import SwiftUI
import ToolboxKit

extension AwakeTool: ToolboxModule {
    func quickView() -> AnyView { AnyView(AwakeQuickView(tool: self)) }
    func detailView() -> AnyView { AnyView(AwakeDetailView(tool: self)) }

    var lidBinding: Binding<Bool> {
        Binding(get: { self.lid.enabled }, set: lid.setEnabled)
    }

    var remoteBinding: Binding<Bool> {
        Binding(get: { self.remote.enabled }, set: remote.setEnabled)
    }
}

private struct MinuteChoices: View {
    var selected: Int?
    let choose: (Int) -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        HStack(spacing: 6) {
            ForEach(AwakeSchedule.choices, id: \.self) { minutes in
                let picked = selected == minutes
                let label = AwakeSchedule.durationLabel(minutes)
                Button {
                    choose(minutes)
                } label: {
                    Text(label).font(.system(size: 12, weight: .medium)).singleLine()
                        .foregroundStyle(picked ? p.accent : p.text)
                        .frame(maxWidth: .infinity, minHeight: 29)
                        .background(picked ? p.softBlue : p.chip, in: Capsule())
                        .contentShape(.capsule)
                }.buttonStyle(Touchable(radius: 15))
                    .accessibilityLabel((selected == nil ? "常亮 " : "选择 ") + label)
                    .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
    }
}

private struct RemainingView<Content: View>: View {
    let session: AwakeSession
    @ViewBuilder let content: (TimeInterval, String) -> Content
    @Environment(\.contentVisible) private var visible
    @Environment(\.catStaticPreview) private var still
    var body: some View {
        if visible && !still {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                display()
            }
        } else {
            display()
        }
    }
    private func display() -> Content {
        let now = Date.now
        let instant = ContinuousClock.now
        return content(
            session.remaining(at: now, instant: instant), session.timeLabel(now: now, instant: instant))
    }
}

struct AwakeQuickView: View {
    let tool: AwakeTool
    @Environment(\.colorScheme) private var scheme

    private var lidSwitch: some View {
        let p = Palette(scheme)
        let deferred = tool.isEnabled && tool.lid.enabled
        return Toggle(isOn: tool.lidBinding) {
            VStack(alignment: .leading, spacing: 2) {
                Text("合盖熄屏").font(.system(size: 12, weight: .medium)).foregroundStyle(p.ink)
                Text(deferred ? "常亮优先" : "仅接电时")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(p.secondary)
            }
        }
        .toggleStyle(CatToggleStyle(mini: true, showsLabel: true))
        .fixedSize()
        .accessibilityLabel("接电合盖自动熄屏")
        .accessibilityHint("单独控制合盖熄屏，定时常亮期间暂停生效")
        .help(tool.lid.detail ?? "接电并仅使用内屏时，合盖 2 秒后请求熄屏。电脑需已保持唤醒。")
    }

    private var subtitle: String {
        if tool.isEnabled { return "计时中" }
        if tool.remote.warning { return "UU 镜像需检查" }
        if tool.remote.enabled && tool.remote.status.ready { return tool.summary.label }
        return tool.notice ?? "跟随系统"
    }

    var body: some View {
        let p = Palette(scheme)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                ControlToggle(
                    title: "屏幕常亮", symbol: "sun.max.fill", isOn: tool.toolEnabledBinding,
                    tint: Color(rgb: 0xed8b11)
                )
                .help(tool.isEnabled ? "结束常亮" : "常亮 " + AwakeSchedule.durationLabel(tool.lastMinutes))
                Button(action: tool.context.openDetails) {
                    ControlLabel(title: tool.descriptor.name, subtitle: subtitle)
                }
                .buttonStyle(.plain).help("设置常亮时间、合盖熄屏和 UU 自动镜像")
                lidSwitch
                Group {
                    if tool.isEnabled {
                        ControlAction(title: "结束", symbol: "stop.fill", action: tool.finish)
                    } else {
                        ControlAction(title: "自定义", symbol: "clock", action: tool.context.openDetails)
                    }
                }.frame(width: 77, alignment: .trailing)
            }.padding(.trailing, 2)
            if let session = tool.session {
                RemainingView(session: session) { remaining, end in
                    HStack(spacing: 7) {
                        Text(AwakeSession.countdown(remaining))
                            .font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                            .accessibilityLabel("剩余时间 " + AwakeSession.countdown(remaining))
                        Spacer()
                        Text("\(end) 结束").font(.system(size: 12)).foregroundStyle(p.secondary)
                    }.padding(.horizontal, 13).frame(height: 32)
                        .background(p.ink.opacity(0.065), in: .capsule)
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(AwakeSchedule.choices, id: \.self) { minutes in
                        if minutes != AwakeSchedule.choices.first {
                            Rectangle().fill(p.ink.opacity(0.13)).frame(width: 0.75, height: 14)
                        }
                        let name = AwakeSchedule.durationLabel(minutes)
                        Button {
                            tool.begin(.minutes(minutes))
                        } label: {
                            Text(name).font(.system(size: 12.5, weight: .medium)).singleLine()
                                .frame(maxWidth: .infinity, minHeight: 32).contentShape(.rect)
                        }
                        .buttonStyle(Touchable(radius: 16))
                        .accessibilityLabel("常亮 " + name)
                    }
                }.background(p.ink.opacity(p.dark ? 0.105 : 0.07), in: .capsule)
            }
            if let message = tool.problem {
                Text(message).font(.callout).foregroundStyle(p.warning)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 5)
            }
            if let message = tool.lid.problem {
                Text(message).font(.callout).foregroundStyle(p.warning)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 5)
            }
        }.padding(.horizontal, 11).padding(.vertical, 8)
    }
}

struct AwakeDetailView: View {
    private enum Mode: String {
        case duration = "awake.timer"
        case custom = "awake.custom"
        case until = "awake.until"
    }
    private var sections: [ToolSection] {
        var items: [ToolSection] =
            tool.session == nil
            ? [
                ToolSection(Mode.duration.rawValue, "常用时长"), ToolSection(Mode.custom.rawValue, "自定时长"),
                ToolSection(Mode.until.rawValue, "指定时刻"),
            ]
            : [ToolSection("awake.remaining", "本次常亮")]
        items.append(
            ToolSection(
                "awake.automation", "自动化", targets: ["awake.auto", "awake.displayProfile"],
                attention: tool.remote.warning || tool.lid.problem != nil))
        return items
    }
    let tool: AwakeTool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    @Environment(\.catStaticPreview) private var still
    @Environment(\.contentVisible) private var visible
    @Environment(\.atmosphere) private var atmosphere
    @LocalState private var mode: Mode
    @LocalState private var preset: Int
    @LocalState private var minutes: String
    @LocalState private var until = Date.now.addingTimeInterval(3600)
    private var p: Palette { Palette(scheme) }

    init(tool: AwakeTool) {
        self.tool = tool
        let isPreset = AwakeSchedule.choices.contains(tool.lastMinutes)
        _mode = LocalState(initialValue: isPreset ? .duration : .custom)
        _preset = LocalState(initialValue: isPreset ? tool.lastMinutes : 30)
        _minutes = LocalState(initialValue: String(tool.lastMinutes))
        #if DEBUG
            if tool.showClockFixture {
                _mode = LocalState(initialValue: .until)
                _until = LocalState(initialValue: Calendar.current.startOfDay(for: .now))
            }
        #endif
    }

    private var selected: Int? { AwakeSchedule.parseMinutes(minutes) }
    private var schedule: AwakeSchedule? {
        switch mode {
        case .duration: return .minutes(preset)
        case .custom: return selected.map(AwakeSchedule.minutes)
        case .until:
            let cal = Calendar.autoupdatingCurrent
            return .until(hour: cal.component(.hour, from: until), minute: cal.component(.minute, from: until))
        }
    }

    var body: some View {
        SettingsBody {
            VStack(spacing: 16) {
                TimelineView(.animation(minimumInterval: tool.session == nil ? 60 : 1, paused: !visible || still))
                { _ in
                    header(now: .now)
                }
                ToolSections(
                    sections, initial: tool.session == nil ? mode.rawValue : "awake.remaining",
                    choose: { if let next = Mode(rawValue: $0) { mode = next } }
                ) { section in
                    if section != "awake.automation" {
                        VStack(alignment: .leading, spacing: 12) {
                            SettingsReveal(expanded: tool.session == nil) {
                                timingRow(section)
                            }
                            if tool.session != nil {
                                SettingLine(title: "常亮中", note: "计时结束后，显示器恢复系统的睡眠规则。") { EmptyView() }
                            }
                            if tool.saveFailed {
                                SettingsNote("本次时长未保存，下次打开时会使用原有设置。", warning: true)
                            }
                            SettingsNote("常亮会增加耗电，退出工具箱后结束。合盖时仍需 UU 等服务保持唤醒。")
                                .padding(.horizontal, ToolMetrics.rowInset - 4)
                        }
                        .animation(motion ? Motion.disclosure : nil, value: tool.session == nil)
                    } else {
                        SettingsGroup(title: "") {
                            SettingLine(
                                title: "接电合盖自动熄屏",
                                note: "合盖 2 秒后熄灭内建屏。外接屏幕、远控或常亮时跳过。"
                            ) {
                                SwitchView(label: "接电合盖自动熄屏", binding: tool.lidBinding)
                                    .testLocation("awake.lid")
                            }
                            if let info = tool.lid.detail {
                                SettingsNote(info, warning: tool.lid.problem != nil)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
                                    .padding(
                                        .bottom, 9)
                            }
                            SettingDivider()
                            SettingLine(
                                title: "被 UU 控制时使用虚拟主屏",
                                note: tool.remote.warning ? nil : tool.remote.note ?? "内建屏在线时会镜像虚拟屏。"
                            ) {
                                SwitchView(label: "被控时将 UU 虚拟屏设为主屏", binding: tool.remoteBinding)
                                    .testLocation("awake.remote")
                                    .help("仅在这台 Mac 被 UU 控制时调整。关闭后保留当前布局。")
                            }
                            if tool.remote.warning, let note = tool.remote.note {
                                SettingsNote(note, warning: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, ToolMetrics.rowInset - 4).padding(.bottom, 11)
                            }
                            SettingDivider()
                            MoreSettings(id: "awake.displayProfile", title: "主屏与镜像") {
                                SettingLine(title: "UU 虚拟主屏", note: "4K，缩放为 1920 × 1080 HiDPI，60 Hz") {
                                    EmptyView()
                                }
                                SettingDivider()
                                SettingLine(title: "内建屏幕", note: "在线时镜像虚拟主屏，离线时保持现状。关闭自动调整后保留当前布局。") {
                                    EmptyView()
                                }
                                .testLocation("awake.builtin")
                            }
                        }.id("awake.auto")

                    }
                }
            }
        }
        .onChange(of: tool.lastMinutes) { _, value in
            if AwakeSchedule.choices.contains(value) {
                preset = value
            } else {
                minutes = String(value)
                mode = .custom
            }
        }
    }

    private func header(now: Date) -> some View {
        let active = tool.session
        let remaining = active?.remaining(at: now, instant: .now)
        let target = schedule?.end(from: now)
        let label: String
        let caption: String
        let phase: Double
        if let active, let remaining {
            label = AwakeSession.countdown(remaining)
            caption = "预计 \(active.timeLabel(now: now, instant: .now)) 结束"
            phase = 1.25
        } else if let target {
            let end = AwakeSchedule.endLabel(target, now: now)
            let count = max(1, Int(ceil(target.timeIntervalSince(now) / 60)))
            label = mode == .until ? String(end.suffix(5)) : AwakeSchedule.durationLabel(count)
            caption =
                mode == .until
                ? (end.hasPrefix("明天") ? "明天结束" : "今天结束") + "，约 " + AwakeSchedule.durationLabel(count)
                : "预计 \(end) 结束"
            phase = min(1, max(0, log2(Double(count) / 15) / 3))
        } else {
            label = "自定时长"
            caption = "请输入 1 至 1440 之间的整数分钟"
            phase = 0
        }
        return ToolHeader {
            VStack(alignment: .leading, spacing: 4) {
                Text(active == nil ? "定时常亮" : "常亮剩余时间")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                ZStack(alignment: .leading) {
                    durationTitle(label, active: active != nil)
                        .font(.system(size: label.count > 8 ? 32 : 46, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.58)
                        .contentTransition(active == nil ? .identity : .numericText(countsDown: true))
                        .id(active == nil ? label : "countdown")
                        .transition(motion ? Motion.reading : .identity)
                }
                .frame(minHeight: 55, alignment: .leading)
                .clipped()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isHeader)
                .animation(motion ? Motion.focus : nil, value: label)
                ZStack(alignment: .leading) {
                    Text(caption)
                        .font(.system(size: 12.5)).monospacedDigit()
                        .foregroundStyle(
                            target == nil && active == nil ? p.warning : Color(nsColor: .secondaryLabelColor)
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        .id(caption)
                        .transition(
                            motion
                                ? .asymmetric(
                                    insertion: .opacity.animation(Motion.incoming),
                                    removal: .opacity.animation(Motion.outgoing)) : .identity)
                }
                .animation(motion ? Motion.focus : nil, value: caption)
                if let active, let remaining {
                    GeometryReader { proxy in
                        Capsule().fill(.primary.opacity(0.09))
                            .overlay(alignment: .leading) {
                                Capsule().fill(p.accent)
                                    .frame(width: proxy.size.width * max(0, min(1, remaining / active.length)))
                                    .animation(motion ? .linear(duration: 1) : nil, value: remaining)
                            }
                    }
                    .frame(maxWidth: 190, maxHeight: 4).frame(height: 4).padding(.top, 5)
                    .accessibilityHidden(true)
                }
            }
        } actions: {
            PrimaryAction(
                title: active == nil ? "开始常亮" : "提前结束",
                symbol: active == nil ? "play.fill" : "stop.fill", stopping: active != nil
            ) {
                if active != nil { tool.finish() } else if let schedule { tool.begin(schedule) }
            }
            .disabled(active == nil && schedule == nil)
            .testLocation(active == nil ? "awake.begin" : "awake.finish")
        }
        .onChange(of: phase) { _, next in atmosphere?.response = 1.55 * (next - 0.33) }
    }

    @ViewBuilder private func durationTitle(_ label: String, active: Bool) -> some View {
        let parts = label.split(separator: " ")
        if !active && parts.count == 2 && Int(parts[0]) != nil {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(parts[0])
                Text(parts[1]).font(.system(size: 22, weight: .medium))
            }
        } else {
            Text(label)
        }
    }

    @ViewBuilder private func timingRow(_ section: String) -> some View {
        if section == Mode.duration.rawValue {
            DurationScale(minutes: $preset)
        } else if section == Mode.custom.rawValue {
            SettingLine(title: "持续时间", note: "可设 1 至 1440 分钟") {
                HStack(spacing: 7) {
                    TextField("分钟", text: $minutes)
                        .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 62)
                        .accessibilityLabel("常亮时长，单位为分钟").testLocation("awake.custom")
                    Text("分钟").foregroundStyle(.secondary)
                    Stepper(
                        "调整分钟数",
                        value: Binding(get: { selected ?? tool.lastMinutes }, set: { minutes = String($0) }),
                        in: AwakeSchedule.limits
                    ).labelsHidden()
                }
            }
        } else {
            SettingLine(title: "结束时刻", note: "已过的时刻将安排在明天。") {
                DatePicker("结束时刻", selection: $until, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.stepperField).labelsHidden().testLocation("awake.until")
            }
        }
    }
}
