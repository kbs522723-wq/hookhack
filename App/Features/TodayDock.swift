import SwiftUI
import HookHackCore

struct TodayDock: View {
    @Environment(\.hookReduceMotion) private var reduced
    @Namespace private var glass
    @Binding var expanded: Bool
    let hasRitual: Bool
    let hasReplace: Bool
    let record: () -> Void
    let choose: (PlanKind) -> Void

    var body: some View {
        Group {
            if reduced { controls.id(expanded).transition(.opacity) }
            else { GlassEffectContainer(spacing: Space.pad) { controls } }
        }
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.small) { buttons }
                .fixedSize(horizontal: true, vertical: false)
            VStack(spacing: Space.small) { buttons }
        }
    }

    @ViewBuilder private var buttons: some View {
        dockButton(expanded ? "閉じる" : "操作", symbol: expanded ? "xmark" : "plus",
                   key: "toggle", compact: expanded) {
            withAnimation(reduced ? Motion.fade : Motion.quick) { expanded.toggle() }
        }
        if expanded {
            dockButton("記録", symbol: "square.and.pencil", key: "record", action: record)
            dockButton("儀式", symbol: "list.number", key: "ritual") { choose(.ritual) }.disabled(!hasRitual)
            dockButton("1拍おく", symbol: "pause", key: "pause") { choose(.replace) }.disabled(!hasReplace)
        }
    }

    private func dockButton(_ title: String, symbol: String, key: String, compact: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.tiny) {
                Image(systemName: symbol)
                if !compact { Text(title) }
            }
            .font(.subheadline.weight(.semibold)).skeletonInk()
            .padding(.horizontal, Space.small)
            .frame(minWidth: Space.hit, minHeight: Space.hit)
            .hookGlass(radius: Radius.dock, tint: key == "record" ? Ink.dockTint : nil,
                       interactive: !reduced)
        }
        .buttonStyle(.plain)
        .glassEffectID(reduced ? Optional<String>.none : key, in: glass)
        .accessibilityLabel(title)
        .accessibilityIdentifier("dock.\(key)")
    }
}
