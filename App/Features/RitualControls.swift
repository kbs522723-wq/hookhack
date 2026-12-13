import SwiftUI
import HookHackCore

struct RitualControls: View {
    @Environment(\.hookReduceMotion) private var reduced
    @Namespace private var glass
    let run: RitualRun
    let act: (RitualAction) -> Void
    let scratch: () -> Void
    @State private var confirming = false

    var body: some View {
        Group {
            if reduced {
                buttons.id(run.shortened).transition(.opacity)
            } else {
                GlassEffectContainer(spacing: Space.tiny) { buttons }
                    .padding(.horizontal, run.shortened ? Space.pad : 0)
            }
        }
        .animation(reduced ? Motion.fade : Motion.quick, value: run.shortened)
        .confirmationDialog("儀式を途中で終えますか？", isPresented: $confirming) {
            Button("途中で終える") { act(.abandon) }.accessibilityIdentifier("ritual.confirmEnd")
            Button("キャンセル", role: .cancel) {}
        }
    }

    private var buttons: some View {
        VStack(spacing: Space.small) {
            AdaptiveActions {
                Button { act(.complete) } label: { Label("完了", systemImage: "checkmark") }
                    .buttonStyle(ActionGlass(primary: true))
                    .glassEffectID(reduced ? nil : "complete", in: glass)
                    .disabled(run.state != .running)
                    .accessibilityIdentifier("ritual.complete")
                Button("省略") { act(.skip) }
                    .buttonStyle(ActionGlass())
                    .glassEffectID(reduced ? nil : "skip", in: glass)
                    .disabled(run.state != .running)
                    .accessibilityIdentifier("ritual.skip")
            }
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
                    Button("途中で終える") { confirming = true }.accessibilityIdentifier("ritual.end")
                } label: {
                    Image(systemName: "ellipsis").skeletonInk().frame(minWidth: Space.hit, maxWidth: .infinity, minHeight: Space.hit)
                }
                .accessibilityLabel("その他の操作").accessibilityIdentifier("ritual.more")
            }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: Space.hit)
            .hookGlass(radius: Radius.dock)
            .glassEffectID(reduced ? nil : "options", in: glass)
        }
    }
}
