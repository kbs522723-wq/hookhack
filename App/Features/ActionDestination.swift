import SwiftUI
import HookHackCore

enum ActionDestination: Identifiable {
    case ritual(String, String?), pause(String)

    var id: String {
        switch self {
        case let .ritual(plan, run): "ritual.\(run ?? plan)"
        case let .pause(plan): "pause.\(plan)"
        }
    }
}

struct RitualAccessory: ViewModifier {
    let run: RitualRun?
    let open: (ActionDestination) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: run != nil) { accessory }
        } else if run != nil {
            content.tabViewBottomAccessory { accessory }
        } else {
            content
        }
    }

    @ViewBuilder private var accessory: some View {
        if let run, let step = run.currentStep {
            Button { open(.ritual(run.planID, run.id)) } label: {
                HStack {
                    Image(systemName: run.state == .paused ? "pause" : "list.number")
                    Text(step.title).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.up")
                }
                .padding(.horizontal, Space.pad)
                .frame(minHeight: Space.hit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(run.state == .paused ? "休止中" : "実行中")、\(step.title)")
            .accessibilityIdentifier("today.ritualAccessory")
        }
    }
}
