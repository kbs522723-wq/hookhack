import AppIntents
import Foundation

nonisolated struct ControlSignalIntent: AppIntent {
    static let title: LocalizedStringResource = "機会を記録"
    static let isDiscoverable = false
    @Parameter(title: "計画") var planID: String?

    init() {}
    init(planID: String?) { self.planID = planID }

    func perform() async throws -> some IntentResult {
        guard let planID else { throw HookActionError.unavailable }
        try await HookActions.signal(planID, source: .control)
        return .result()
    }
}

nonisolated enum HookControlDestination: String, AppEnum {
    case pause
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "画面")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.pause: "1拍おく"]
}

nonisolated struct ControlPauseIntent: OpenIntent {
    static let title: LocalizedStringResource = "1拍おく"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground(.deferred)
    @Parameter(title: "画面") var target: HookControlDestination
    @Parameter(title: "計画") var planID: String?

    init() {}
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
