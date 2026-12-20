import AppIntents
import Foundation

struct ControlSignalIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "機会を記録"
    nonisolated static let isDiscoverable = false
    @Parameter(title: "計画") var planID: String?

    nonisolated init() {}
    init(planID: String?) { self.planID = planID }

    func perform() async throws -> some IntentResult {
        guard let planID else { throw HookActionError.unavailable }
        try await HookActions.signal(planID, source: .control)
        return .result()
    }
}

nonisolated enum HookControlDestination: String, AppEnum {
    case pause, scratch
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "画面")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.pause: "1拍おく", .scratch: "脱線メモ"]
}

struct ControlScratchIntent: OpenIntent {
    nonisolated static let title: LocalizedStringResource = "脱線メモ"
    nonisolated static let isDiscoverable = false
    nonisolated static let supportedModes: IntentModes = .foreground(.deferred)
    @Parameter(title: "画面") var target: HookControlDestination

    nonisolated init() {}
    init(target: HookControlDestination) { self.target = target }

    func perform() async throws -> some IntentResult {
        try PendingRoute(.scratch, planID: "").save()
        return .result()
    }
}

struct ControlPauseIntent: OpenIntent {
    nonisolated static let title: LocalizedStringResource = "1拍おく"
    nonisolated static let isDiscoverable = false
    nonisolated static let supportedModes: IntentModes = .foreground(.deferred)
    @Parameter(title: "画面") var target: HookControlDestination
    @Parameter(title: "計画") var planID: String?

    nonisolated init() {}
    init(planID: String?) {
        target = .pause
        self.planID = planID
    }

    func perform() async throws -> some IntentResult {
        let id: String
        if let planID {
            id = planID
        } else {
            let plans = try await HookPlanQuery.plans(.replace)
            guard plans.count == 1, let plan = plans.first else { throw HookActionError.unavailable }
            id = plan.id
        }
        try await HookActions.signal(id, source: .control, route: .pause)
        return .result()
    }
}
