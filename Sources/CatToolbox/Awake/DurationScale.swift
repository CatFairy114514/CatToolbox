import AppKit
import SwiftUI

/// A discrete scale: dragging follows the pointer directly, releasing settles
/// on the nearest labelled duration. It only changes the draft, never starts a timer.
struct DurationScale: View {
    @Binding var minutes: Int
    @Environment(\.catMotion) private var motion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.isEnabled) private var enabled
    @LocalState private var position: CGFloat?
    @LocalState private var hovering = false
    private let choices = AwakeSchedule.choices
    private var index: Int { choices.firstIndex(of: minutes) ?? 0 }

    var body: some View {
        let p = Palette(scheme)
        let color = Color(rgb: p.dark ? 0xa9a3ff : 0x6054e8)
        GeometryReader { geometry in
            let inset: CGFloat = 35
            let width = max(1, geometry.size.width - 2 * inset)
            let stride = width / CGFloat(choices.count - 1)
            let target = CGFloat(index) * stride
            let progress = position ?? target
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(.primary.opacity(p.dark ? 0.14 : 0.085))
                    .frame(width: width, height: 5)
                    .overlay(alignment: .leading) {
                        Capsule().fill(
                            LinearGradient(colors: [p.blue, color], startPoint: .leading, endPoint: .trailing)
                        )
                        .frame(width: max(0, progress))
                    }
                    .offset(x: inset, y: 12)
                ForEach(choices.indices, id: \.self) { i in
                    let choice = choices[i]
                    let picked = choice == minutes
                    Circle().fill(i <= index ? color : (p.dark ? Color(white: 0.47) : Color(white: 0.8)))
                        .frame(width: 8, height: 8)
                        .offset(x: inset + CGFloat(i) * stride - 4, y: 10.5)
                    Button {
                        minutes = choice
                    } label: {
                        Text(AwakeSchedule.durationLabel(choice))
                            .font(.system(size: 14, weight: picked ? .semibold : .regular))
                            .foregroundStyle(picked ? p.ink : p.secondary)
                            .underline(picked && differentiate)
                            .frame(width: inset * 2, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(Touchable(radius: 16, scale: 0.94))
                    .accessibilityAddTraits(picked ? .isSelected : [])
                    .testLocation("awake.minutes.\(choice)")
                    .offset(x: CGFloat(i) * stride, y: 29)
                }
                ZStack {
                    Circle().fill(.white).shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                    Circle().strokeBorder(.black.opacity(0.09), lineWidth: 0.65)
                    Circle().fill(color).padding(5.5)
                }
                .frame(width: 23, height: 23)
                .scaleEffect(!motion ? 1 : position != nil ? 1.19 : hovering ? 1.09 : 1)
                .animation(motion ? Motion.spring : nil, value: hovering)
                .offset(x: inset + progress - 11.5, y: 3)
                ScalePointer { x, released in
                    guard enabled else {
                        position = nil
                        return
                    }
                    position = released ? nil : min(width, max(0, x - inset))
                    select(x - inset, stride: stride)
                }
                .frame(width: geometry.size.width, height: 29)
                .onHover { hovering = $0 }
                .accessibilityHidden(true)
                .testLocation("awake.scale")
            }
            .animation(motion && position == nil ? Motion.selection : nil, value: index)
            .animation(motion && position == nil ? Motion.spring : nil, value: position != nil)
        }
        .frame(height: 63)
        .padding(.horizontal, ToolMetrics.rowInset).padding(.vertical, 17)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("常亮时长")
        .accessibilityValue(AwakeSchedule.durationLabel(minutes))
        .accessibilityAdjustableAction { direction in
            let next = index + (direction == .increment ? 1 : -1)
            if enabled && choices.indices.contains(next) { minutes = choices[next] }
        }
    }

    private func select(_ x: CGFloat, stride: CGFloat) {
        let next = Int(min(CGFloat(choices.count - 1), max(0, x / stride)).rounded())
        if minutes != choices[next] { minutes = choices[next] }
    }
}

/// AppKit keeps the local pointer capture through the entire drag, even when
/// it crosses the edge of the scroll view. The labelled buttons remain separate.
private struct ScalePointer: NSViewRepresentable {
    let changed: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> Pointer { Pointer(frame: .zero) }
    func updateNSView(_ view: Pointer, context: Context) { view.changed = changed }
    static func dismantleNSView(_ view: Pointer, coordinator: ()) { view.changed = nil }

    final class Pointer: NSView {
        var changed: ((CGFloat, Bool) -> Void)?
        private var pressing = false
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            pressing = true
            update(event, released: false)
        }
        override func mouseDragged(with event: NSEvent) {
            if pressing { update(event, released: false) }
        }
        override func mouseUp(with event: NSEvent) {
            if pressing { update(event, released: true) }
            pressing = false
        }
        private func update(_ event: NSEvent, released: Bool) {
            changed?(convert(event.locationInWindow, from: nil).x - bounds.minX, released)
        }
    }
}
