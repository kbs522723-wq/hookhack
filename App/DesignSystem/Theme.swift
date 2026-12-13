import SwiftUI

enum Radius {
    static let choice: CGFloat = 8, button: CGFloat = 12, card: CGFloat = 16, dock: CGFloat = 14
}

enum Space {
    static let tiny: CGFloat = 4, small: CGFloat = 8, gap: CGFloat = 12, pad: CGFloat = 16
    static let page: CGFloat = 20, section: CGFloat = 28, hit: CGFloat = 44
}

nonisolated enum Motion {
    static let quick = Animation.spring(duration: 0.24, bounce: 0.10)
    static let quiet = Animation.spring(duration: 0.36, bounce: 0)
    static let fade = Animation.easeOut(duration: 0.18)
    static let rowFade = Animation.easeOut(duration: 0.16)
    static let reveal = Animation.easeOut(duration: 0.24)
    static let shortReveal = Animation.easeOut(duration: 0.15)
    static let check = Animation.easeOut(duration: 0.22)
    static let stagger = 0.028, shimmer = 1.4, daylight = 40.0
    static let rowScale: CGFloat = 0.985, pressScale: CGFloat = 0.975, rise: CGFloat = 10
    static let edgeOpacity = 0.92
}

struct Backdrop: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.hookReduceMotion) private var reduced
    var body: some View {
        ZStack {
            Ink.canvas
            if !solid && !model.settings.reduceTransparency {
                let frozen = reduced || model.settings.stillBackdrop
                    || (model.settings.hold && model.settings.phase != nil)
                TimelineView(.animation(minimumInterval: 1 / 12, paused: frozen)) { context in
                    let t = frozen ? 0 : sin(context.date.timeIntervalSinceReferenceDate * .pi / Motion.daylight)
                    LinearGradient(colors: [Ink.accent.opacity(0.05), .clear, Ink.sand.opacity(0.14)],
                                   startPoint: UnitPoint(x: 0.2 + 0.2 * t, y: 0),
                                   endPoint: UnitPoint(x: 0.8 + 0.2 * t, y: 1))
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct HookGlass: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: CGFloat
    let tint: Color?
    let interactive: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        if solid || model.settings.reduceTransparency {
            // ガラスを使わない表示でも、主となる操作の色味を残す。
            content
                .background { shape.fill(Ink.paper).overlay { if let tint { shape.fill(tint) } } }
                .overlay { shape.strokeBorder(Ink.line(contrast)) }
        } else {
            content.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        }
    }
}

extension View {
    func hookGlass(radius: CGFloat, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(HookGlass(radius: radius, tint: tint, interactive: interactive))
    }
}
