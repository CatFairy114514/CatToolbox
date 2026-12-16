#if DEBUG
    import Foundation
    import Observation
    import SwiftUI
    import ToolboxKit

    /// Small, runnable extension template. Loaded only by the development layout scenarios.
    /// Each instance demonstrates independent storage, a background task, and two SwiftUI surfaces.
    @MainActor
    @Observable
    final class ExampleModule: ToolboxModule {
        struct Preferences: Codable {
            var enabled = false
            var interval = 10
        }
        static func registration(index: Int, name: String? = nil) -> ToolRegistration {
            ToolRegistration(
                ToolDescriptor(id: "example-\(index)", name: name ?? "示例工具 \(index)", symbol: "timer")
            ) {
                context in
                ExampleModule(context: context)
            }
        }
        let descriptor: ToolDescriptor
        let context: ToolContext
        private let pulse = ToolPulse()
        private var preferences: Preferences
        private var checks = 0
        var isEnabled: Bool { preferences.enabled }
        var summary: ToolSummary { ToolSummary(isEnabled ? .active : .inactive, isEnabled ? "运行中" : "已暂停") }

        init(context: ToolContext) {
            self.context = context
            descriptor = context.descriptor
            preferences = context.storage.read(Preferences.self) ?? Preferences()
        }
        func start() {
            if isEnabled {
                pulse.start(every: .seconds(preferences.interval)) { [weak self] in
                    self?.checks += 1
                }
            }
        }
        func stop() async { pulse.stop() }
        func refresh(_ reason: RefreshReason) {
            if reason == .manual && isEnabled { checks += 1 }
        }
        func setEnabled(_ value: Bool) {
            var next = preferences
            next.enabled = value
            do {
                try context.storage.write(next)
                preferences = next
                if value { start() } else { pulse.stop() }
                context.record(value ? "已开启。" : "已关闭。", kind: .setting)
            } catch {
                context.record("保存设置失败。", kind: .warning)
            }
        }
        func quickView() -> AnyView {
            AnyView(
                ToolQuickCard(title: descriptor.name, openDetails: context.openDetails) {
                    SwitchView(label: "后台采样", binding: self.toolEnabledBinding, mini: true, showText: true)
                } content: {
                    HStack {
                        ToolStatusLabel(summary: self.summary)
                        Spacer()
                        ToolActionButton(title: "立即检查", symbol: "arrow.clockwise", compact: true) {
                            self.refresh(.manual)
                        }.disabled(!self.isEnabled)
                    }.padding(.top, 11)
                }
            )
        }

        func detailView() -> AnyView {
            AnyView(
                ToolPage(title: descriptor.name, subtitle: "每 \(preferences.interval) 秒检查一次。") {
                    SwitchView(label: "后台采样", binding: self.toolEnabledBinding, showText: true)
                } content: {
                    SettingsGroup(title: "运行状态") {
                        SettingLine(symbol: "clock", title: "已检查 \(self.checks) 次") {
                            ToolStatusLabel(summary: self.summary)
                        }
                        SettingDivider()
                        SettingLine(symbol: "arrow.clockwise", title: "手动检查") {
                            ToolActionButton(title: "立即检查", highlighted: true) { self.refresh(.manual) }
                                .disabled(!self.isEnabled)
                        }
                    }
                }
            )
        }
    }
#endif
