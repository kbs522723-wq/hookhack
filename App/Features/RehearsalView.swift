import SwiftUI
import HookHackCore

struct RehearsalView: View {
    private enum Step { case cue, action, done }

    @Environment(\.hookReduceMotion) private var reduced
    @State private var step: Step = .cue
    let content: PlanContent
    let close: () -> Void

    var body: some View {
        PageColumn {
            switch step {
            case .cue:
                prompt("きっかけの場面を思い浮かべる", text: content.cue.text, id: "rehearsal.cue")
                Button("思い浮かべた") { move(.action) }
                    .accessibilityIdentifier("rehearsal.imagined")
            case .action:
                prompt("最初の一動作を、いま1回やってみる", text: content.firstAction, id: "rehearsal.action")
                Button("やってみた") { move(.done) }
                    .accessibilityIdentifier("rehearsal.tried")
            case .done:
                PaperCard {
                    Text("予行を終えた。この予行は記録に入りません。")
                        .font(.title3).accessibilityIdentifier("rehearsal.done")
                }
                Button("閉じる", action: close)
                    .accessibilityIdentifier("rehearsal.close")
            }
        }
        .buttonStyle(HookButton(primary: true))
        .id(step)
        .transition(.opacity)
        .background(Ink.canvas)
        .navigationTitle("試す")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { SheetClose(id: "rehearsal.sheetClose") }
    }

    private func prompt(_ heading: String, text: String, id: String) -> some View {
        PaperCard {
            Text(heading).font(.headline).accessibilityAddTraits(.isHeader)
            Text(text).font(.title2.weight(.semibold)).accessibilityIdentifier(id)
        }
    }

    private func move(_ next: Step) {
        withAnimation(reduced ? Motion.fade : Motion.quiet) { step = next }
    }
}
