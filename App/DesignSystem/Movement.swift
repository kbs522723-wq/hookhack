import SwiftUI

private struct RowAppearance: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.hookReduceMotion) private var reduced
    @Environment(\.redactionReasons) private var redaction
    @Environment(\.rowsRevealed) private var revealed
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
            .onAppear { reveal() }
            // 骨格から中身へ同じ行が引き継がれたときも、ここで必ず見える状態にする。
            .onChange(of: redaction.isEmpty) { _, _ in reveal() }
            // 骨格の下で先に組み立てられた行は、骨格が薄れ始める合図で入場する。
            .onChange(of: revealed) { _, _ in reveal() }
    }

    private func reveal() {
        guard redaction.isEmpty, revealed, !visible else { return }
        if model.appearedRows.contains(id) {
            visible = true
            return
        }
        model.appearedRows.insert(id)
        let delay = index < 6 ? Double(index) * Motion.stagger : 0
        withAnimation(reduced ? Motion.rowFade : Motion.quiet.delay(delay)) {
            visible = true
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
    // 文字を大きくする設定では記号も大きくなる。枠も合わせて広げ、隣の文字に重ならないようにする。
    @ScaledMetric(relativeTo: .headline) private var side: CGFloat = Space.pad
    var started: Bool
    var body: some View {
        ZStack {
            Image(systemName: "play.fill").opacity(started ? 0 : 1)
            RecordCheck().trim(from: 0, to: started ? 1 : 0)
                .stroke(style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                .animation(reduced ? nil : Motion.check, value: started)
        }
        .frame(width: side, height: side)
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
