import SwiftUI

private struct RowAppearance: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.hookReduceMotion) private var reduced
    @Environment(\.redactionReasons) private var redaction
    let id: String
    let index: Int
    @State private var visible = false

    func body(content: Content) -> some View {
        let noMotion = reduced
        let shown = visible || !redaction.isEmpty || model.appearedRows.contains(id)
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduced ? 1 : Motion.rowScale)
            .offset(y: shown || reduced ? 0 : Motion.rise)
            .scrollTransition { effect, phase in
                effect.opacity(noMotion || phase.isIdentity ? 1 : Motion.edgeOpacity)
                    .scaleEffect(noMotion || phase.isIdentity ? 1 : Motion.rowScale)
            }
            .onAppear {
                guard redaction.isEmpty, !model.appearedRows.contains(id) else { return }
                let delay = index < 6 ? Double(index) * Motion.stagger : 0
                let animation = reduced ? Motion.rowFade : Motion.quiet.delay(delay)
                withAnimation(animation) {
                    visible = true
                    model.appearedRows.insert(id)
                }
            }
    }
}

// Shape の要件は actor に属さない。本体の既定（MainActor）から外す。
nonisolated struct RecordCheck: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX + rect.width * 0.15, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.4, y: rect.maxY * 0.75))
            path.addLine(to: CGPoint(x: rect.maxX * 0.87, y: rect.minY + rect.height * 0.22))
        }
    }
}

struct StartMark: View {
    @Environment(\.hookReduceMotion) private var reduced
    var started: Bool
    var body: some View {
        ZStack {
            Image(systemName: "play.fill").opacity(started ? 0 : 1)
            RecordCheck().trim(from: 0, to: started ? 1 : 0)
                .stroke(style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                .animation(reduced ? nil : Motion.check, value: started)
        }
        .frame(width: Space.pad, height: Space.pad)
        .accessibilityHidden(true)
    }
}

extension View {
    func enterRow(_ id: String, index: Int) -> some View { modifier(RowAppearance(id: id, index: index)) }
}

struct MetricText: View {
    @Environment(\.hookReduceMotion) private var reduced
    let value: Int
    var body: some View {
        Text(value, format: .number).monospacedDigit()
            .contentTransition(reduced ? .identity : .numericText())
            .animation(reduced ? nil : Motion.quick, value: value)
            .skeletonInk()
    }
}
