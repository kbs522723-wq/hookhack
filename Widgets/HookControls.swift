import AppIntents
import SwiftUI
import WidgetKit

struct OpportunityConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "機会を記録"
    @Parameter(title: "計画") var plan: HookPlanEntity?
}

struct PauseConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "1拍おく"
    @Parameter(title: "置き換えの計画", optionsProvider: ReplacementOptions()) var plan: HookPlanEntity?
}

struct OpportunityControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "hook.control.opportunity", intent: OpportunityConfiguration.self) { config in
            ControlWidgetButton(action: ControlSignalIntent(planID: config.plan?.id)) {
                Label("機会を記録", systemImage: "square.and.pencil")
            }
        }
        .displayName("機会を記録")
    }
}

struct PauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "hook.control.pause", intent: PauseConfiguration.self) { config in
            ControlWidgetButton(action: ControlPauseIntent(planID: config.plan?.id)) {
                Label("1拍おく", systemImage: "pause")
            }
        }
        .displayName("1拍おく")
    }
}

struct ScratchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "hook.control.scratch") {
            ControlWidgetButton(action: ControlScratchIntent(target: .scratch)) {
                Label("脱線メモ", systemImage: "note.text")
            }
        }
        .displayName("脱線メモ")
    }
}
