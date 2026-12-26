import SwiftUI

/// A single response for each kind of movement. The system drives the presentation
/// on the display's refresh clock and can retarget an in-flight spring.
enum Motion {
    /// Debug recordings sample the native window more slowly to leave time for
    /// image export. Interactive windows and regression checks always use 1x.
    static let rate: Double = {
        #if DEBUG
            let args = CommandLine.arguments
            if args.contains("--render") && args.contains("--motion-film") { return 1.0 / 9 }
        #endif
        return 1
    }()

    static func allowed(visible: Bool, enabled: Bool, reduce: Bool, still: Bool) -> Bool {
        visible && enabled && !reduce && !still
    }

    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.89).speed(rate)
    static let quick = Animation.smooth(duration: 0.18).speed(rate)
    static let focus = Animation.spring(response: 0.4, dampingFraction: 0.91).speed(rate)
    static let selection = Animation.spring(response: 0.37, dampingFraction: 0.86, blendDuration: 0.12).speed(
        rate)
    static let disclosure = Animation.spring(response: 0.43, dampingFraction: 0.96).speed(rate)
    static let page = Animation.timingCurve(0.19, 0.88, 0.26, 1, duration: 0.39).speed(rate)
    static let incoming = Animation.timingCurve(0.22, 0.82, 0.26, 1, duration: 0.34).delay(0.065).speed(rate)
    static let outgoing = Animation.easeOut(duration: 0.13).speed(rate)
    static let sample = Animation.smooth(duration: 0.36).speed(rate)
    static let trace = Animation.timingCurve(0.25, 0.72, 0.18, 1, duration: 0.67).speed(rate)
    static let figure = Animation.spring(response: 0.57, dampingFraction: 0.86).speed(rate)

    static var pane: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: PagePosition(y: 17, scale: 0.988, opacity: 0),
                identity: PagePosition(y: 0, scale: 1, opacity: 1)
            ).animation(incoming),
            removal: .modifier(
                active: PagePosition(y: -7, scale: 0.994, opacity: 0),
                identity: PagePosition(y: 0, scale: 1, opacity: 1)
            ).animation(outgoing))
    }

    /// Keep the unit attached to the number when changing between minutes and
    /// hours. The previous line has cleared the baseline before the new one arrives.
    static var reading: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 17)).animation(incoming),
            removal: .opacity.combined(with: .offset(y: -19)).animation(outgoing))
    }

    static var reveal: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: -9)),
            removal: .opacity.combined(with: .offset(y: -5)).animation(outgoing))
    }

    private struct PagePosition: ViewModifier {
        let y: CGFloat
        let scale: CGFloat
        let opacity: Double

        func body(content: Content) -> some View {
            content.scaleEffect(scale, anchor: .top).offset(y: y).opacity(opacity)
        }
    }
}

/// Equal-width choices with one sliding selection. Position is driven by the
/// bound value, so a second click reverses course without an intermediate reset.
struct SlidingPicker<Value: Hashable>: View {
    let label: String
    let options: [Value]
    @Binding var selection: Value
    let width: CGFloat
    var highlighted = false
    var allowsReselection = false
    var marker: ((Value) -> String)?
    let name: (Value) -> String
    @Environment(\.catMotion) private var motion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let dark = scheme == .dark
        let inset: CGFloat = 3
        let unit = (width - inset * 2) / CGFloat(max(1, options.count))
        let position = options.firstIndex(of: selection) ?? 0
        let active = highlighted ? Color(rgb: dark ? 0x157afa : 0x0877eb) : dark ? Color(white: 0.37) : .white
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let chosen = option == selection
                let button = Button {
                    if allowsReselection || option != selection { selection = option }
                } label: {
                    Text(name(option)).font(.system(size: 12.5, weight: chosen ? .semibold : .regular))
                        .underline(chosen && differentiate)
                        .foregroundStyle(chosen ? (highlighted ? .white : .primary) : .primary.opacity(0.76))
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(width: unit, height: 27).contentShape(.capsule)
                }.buttonStyle(Touchable(radius: 14, scale: 0.97))
                    .accessibilityLabel(name(option))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                if let marker { button.testLocation(marker(option)) } else { button }
            }
        }
        .background(alignment: .leading) {
            Capsule().fill(active)
                .overlay(
                    Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.38 : 0.06), lineWidth: 0.6)
                )
                .shadow(color: .black.opacity(dark ? 0.19 : 0.1), radius: 2, y: 1)
                .frame(width: unit)
                .offset(x: CGFloat(position) * unit)
                .allowsHitTesting(false)
        }
        .padding(inset)
        .background(.primary.opacity(dark ? 0.09 : 0.055), in: .capsule)
        .opacity(enabled ? 1 : 0.5)
        .animation(motion ? Motion.selection : nil, value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityAdjustableAction { change in
            let next = position + (change == .increment ? 1 : -1)
            if enabled && options.indices.contains(next) { selection = options[next] }
        }
    }
}

/// Retain an intrinsic-height subtree and clip to the interpolated height. Measuring
/// at its natural height avoids rewrapping text and moving switches during expansion.
private struct RevealLayout: Layout {
    var fraction: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(.init(width: proposal.width, height: nil))
        return CGSize(width: ideal.width, height: ideal.height * min(1, max(0, fraction)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: nil))
    }
}

struct SettingsReveal<Content: View>: View {
    let expanded: Bool
    @ViewBuilder var content: () -> Content
    @Environment(\.catMotion) private var animate

    var body: some View {
        RevealLayout(fraction: expanded ? 1 : 0) {
            VStack(spacing: 0) {
                if expanded {
                    content().transition(animate ? Motion.reveal : .identity)
                }
            }
        }
        .clipped()
        .allowsHitTesting(expanded)
        .accessibilityHidden(!expanded)
        .animation(animate ? Motion.disclosure : nil, value: expanded)
    }
}
