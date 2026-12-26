import SwiftUI

/// Only changes this app's appearance.
struct AppearancePicker: View {
    let host: Host
    @Environment(\.atmosphere) private var atmosphere
    var body: some View {
        ToolHeader {
            Text("外观").font(.system(size: 31, weight: .semibold)).accessibilityAddTraits(.isHeader)
        } actions: {
            SlidingPicker(
                label: "工具箱外观", options: InterfaceStyle.allCases,
                selection: Binding(get: { host.preferences.theme }, set: host.setAppearance),
                width: 276, name: { $0.rawValue }
            )
            .testLocation("settings.appearance")
        }
        .onChange(of: host.preferences.theme) { _, theme in
            atmosphere?.response = theme == .system ? 0 : theme == .light ? -0.7 : 1
        }
    }
}
