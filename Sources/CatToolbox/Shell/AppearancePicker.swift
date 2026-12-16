import SwiftUI

/// One selection with an animated outline. The sample previews never change the system setting.
struct AppearancePicker: View {
    let host: Host
    @Namespace private var selector
    @Environment(\.colorScheme) private var scheme
    @Environment(\.catMotion) private var motion
    @LocalState private var hovered: InterfaceStyle?
    var body: some View {
        let p = Palette(scheme)
        let selected = host.preferences.theme
        VStack(alignment: .leading, spacing: 11) {
            ToolSectionTitle(title: "外观").padding(.leading, 4)
            HStack(spacing: 16) {
                ForEach(InterfaceStyle.allCases, id: \.self) { style in
                    let active = selected == style
                    Button {
                        if !active { host.setAppearance(style) }
                    } label: {
                        VStack(spacing: 9) {
                            AppearanceSample(style: style)
                                .overlay {
                                    if active {
                                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                                            .strokeBorder(p.blue, lineWidth: 2)
                                            .padding(-3)
                                            .matchedGeometryEffect(id: "selection", in: selector)
                                    }
                                }
                                .shadow(
                                    color: .black.opacity(p.dark ? 0.18 : 0.09), radius: hovered == style ? 7 : 3,
                                    y: 2)
                            HStack(spacing: 5) {
                                Text(style.rawValue).font(
                                    .system(size: 12.5, weight: active ? .semibold : .medium)
                                )
                                .foregroundStyle(active ? p.accent : p.text)
                                if active {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(p.blue)
                                        .font(.system(size: 12))
                                        .transition(.opacity.combined(with: .scale(scale: 0.82)))
                                }
                            }.frame(height: 18)
                        }.frame(maxWidth: .infinity)
                            .contentShape(.rect)
                            .offset(y: motion && hovered == style ? -1.6 : 0)
                    }
                    .buttonStyle(Touchable(radius: 13, scale: 0.981))
                    .onHover { value in
                        if value { hovered = style } else if hovered == style { hovered = nil }
                    }
                    .accessibilityLabel(style.rawValue)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }.padding(.horizontal, 3)
                .animation(motion ? Motion.focus : nil, value: selected)
                .animation(motion ? Motion.quick : nil, value: hovered)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("外观")
    }
}
