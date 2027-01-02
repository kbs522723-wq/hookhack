import SwiftUI
import HookHackCore

struct RitualControls: View {
    @Environment(\.hookReduceMotion) private var reduced
    @Namespace private var glass
    let run: RitualRun
    let returnNote: String
    let act: (RitualAction) -> Void
    let scratch: () -> Void
    @State private var confirming = false
    @State private var endHandoff: String?

    var body: some View {
        Group {
            if reduced {
                VStack(spacing: Space.small) { actions; options }.id(run.shortened).transition(.opacity)
            } else {
                // 「…」のメニューがある行は、ガラスをまとめる入れ物に入れない。入れると、メニューのうち行からはみ出した
                // 項目（脱線メモ）を押しても何も起きなかった（iOS 26 のシミュレータ。入れ物を外すと押せた）。
                VStack(spacing: Space.small) {
                    GlassEffectContainer(spacing: Space.tiny) { actions }
                    options
                }
                .padding(.horizontal, run.shortened ? Space.pad : 0)
            }
        }
        .animation(reduced ? Motion.fade : Motion.quick, value: run.shortened)
        .alert("儀式を途中で終えますか？", isPresented: $confirming) {
            TextField("次の最初の一手（任意）", text: Binding(
                get: { endHandoff ?? "" }, set: { endHandoff = $0 }
            ))
            .accessibilityIdentifier("ritual.endHandoff")
            Button("途中で終える") { act(.abandon(endHandoff ?? "")) }
                .accessibilityIdentifier("ritual.confirmEnd")
            Button("キャンセル", role: .cancel) { endHandoff = nil }
        }
        .onChange(of: run.currentIndex) { endHandoff = nil }
    }

    /// 休止中は押せないことを見た目でも示す。保存の間の一瞬の無効では薄くしない。
    private var dimmed: Bool { run.state == .paused }

    private var actions: some View {
        AdaptiveActions {
            Button { act(.complete) } label: { Label("完了", systemImage: "checkmark") }
                .buttonStyle(ActionGlass(primary: true, dimmed: dimmed))
                .glassEffectID(reduced ? nil : "complete", in: glass)
                .disabled(run.state != .running)
                .accessibilityIdentifier("ritual.complete")
            Button("省略") { act(.skip) }
                .buttonStyle(ActionGlass(dimmed: dimmed))
                .glassEffectID(reduced ? nil : "skip", in: glass)
                .disabled(run.state != .running)
                .accessibilityIdentifier("ritual.skip")
        }
    }

    private var options: some View {
        AdaptiveActions {
            Button { act(run.state == .paused ? .resume : .pause) } label: {
                Text(run.state == .paused ? "再開" : "休止").skeletonInk()
                    .frame(maxWidth: .infinity, minHeight: Space.hit).contentShape(Rectangle())
            }
            .accessibilityIdentifier(run.state == .paused ? "ritual.resume" : "ritual.pause")
            if !run.shortened {
                Button { act(.shorten) } label: {
                    Text("短縮版へ").skeletonInk().frame(maxWidth: .infinity, minHeight: Space.hit).contentShape(Rectangle())
                }
                .accessibilityIdentifier("ritual.shorten")
            }
            Menu {
                Button("脱線メモ", action: scratch).accessibilityIdentifier("ritual.scratch")
                Button("途中で終える") {
                    // 保存に失敗して再び開いたときは、確認欄で編集した文を残す。
                    if endHandoff == nil { endHandoff = RitualRun.oneLine(returnNote) ?? "" }
                    confirming = true
                }
                .accessibilityIdentifier("ritual.end")
            } label: {
                Image(systemName: "ellipsis").skeletonInk().frame(minWidth: Space.hit, maxWidth: .infinity, minHeight: Space.hit)
            }
            .accessibilityLabel("その他の操作").accessibilityIdentifier("ritual.more")
        }
        .buttonStyle(.plain)
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: .infinity, minHeight: Space.hit)
        .hookGlass(radius: Radius.dock)
    }
}
