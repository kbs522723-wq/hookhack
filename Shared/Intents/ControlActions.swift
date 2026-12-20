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
    case pause
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "画面")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.pause: "1拍おく"]
}

// OpenIntent の target の型は操作ごとに別にする。同じ型を2つの操作で使うと、ビルドの AppIntents の書き出しが止まる。
nonisolated enum HookScratchDestination: String, AppEnum {
    case scratch
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "画面")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.scratch: "脱線メモ"]
}

struct ControlScratchIntent: OpenIntent {
    nonisolated static let title: LocalizedStringResource = "脱線メモ"
    nonisolated static let isDiscoverable = false
    nonisolated static let supportedModes: IntentModes = .foreground(.deferred)
    @Parameter(title: "画面") var target: HookScratchDestination

    nonisolated init() {}
    init(target: HookScratchDestination) { self.target = target }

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
