import SwiftUI

enum Ink {
    private static func color(_ value: Int) -> Color {
        Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255,
              blue: Double(value & 255) / 255)
    }
    static let canvas = color(0xFAFAF7)
    static let paper = color(0xFFFFFF)
    static let mutedSurface = color(0xF2F1EC)
    static let ink = color(0x1F2421)
    static let accent = color(0x2E5E4E)
    static let dockTint = accent.opacity(0.12)
    static let caution = color(0x7D5A36)
    static let sand = color(0xDDD9CE)
    static func sub(_ contrast: ColorSchemeContrast) -> Color {
        color(contrast == .increased ? 0x454A46 : 0x6B6F6B)
    }
    static func line(_ contrast: ColorSchemeContrast) -> Color {
        color(contrast == .increased ? 0xBEBDB6 : 0xE3E2DC)
    }
}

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
            if !solid {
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
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: CGFloat
    let tint: Color?
    let interactive: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        if solid {
            content.background(Ink.paper, in: shape).overlay { shape.strokeBorder(Ink.line(contrast)) }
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
