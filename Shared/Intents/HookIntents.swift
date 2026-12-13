import AppIntents
import Foundation
import HookHackCore
import HookHackStore

// 型は既定の分離のままにする。型ごと nonisolated にすると、@Parameter の保存領域がコンパイラに拒否される。
// 枠組みが同期で呼ぶメンバー（題、設定、引数なしの初期化）だけを nonisolated にする。
struct RecordOpportunityIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "機会を記録"
    nonisolated init() {}
    @Parameter(title: "計画") var plan: HookPlanEntity
    @Parameter(title: "操作ID") var operationID: String?

    func perform() async throws -> some IntentResult {
        try await HookActions.signal(plan.id, source: .shortcut, operationID: operationID ?? UUID().uuidString)
        return .result()
    }
}

struct RecordStartedIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "始めたと記録"
    @Parameter(title: "計画") var plan: HookPlanEntity
    @Parameter(title: "量") var amount: Double?
    @Parameter(title: "操作ID") var operationID: String?

    nonisolated init() {}
    init(plan: HookPlanEntity, operationID: String? = nil) {
        self.plan = plan
        self.operationID = operationID
    }

    func perform() async throws -> some IntentResult {
        if let amount, !amount.isFinite || amount < 0 { throw HookActionError.invalidAmount }
        let db = try await HookActions.store(for: plan.id)
        try await db.confirmStart(planID: plan.id, at: .now, amount: amount, operationID: operationID ?? UUID().uuidString)
        await HookActions.didRecord(in: db)
        return .result()
    }
}

struct PauseHookIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "1拍おく"
    nonisolated static let supportedModes: IntentModes = .foreground(.deferred)
    nonisolated init() {}
    @Parameter(title: "置き換えの計画", optionsProvider: ReplacementOptions()) var plan: HookPlanEntity
    @Parameter(title: "操作ID") var operationID: String?

    func perform() async throws -> some IntentResult {
        try await HookActions.signal(plan.id, source: .shortcut, route: .pause, operationID: operationID ?? UUID().uuidString)
        return .result()
    }
}

struct StartRitualIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "儀式を始める"
    nonisolated static let supportedModes: IntentModes = .foreground(.deferred)
    nonisolated init() {}
    @Parameter(title: "儀式の計画", optionsProvider: RitualOptions()) var plan: HookPlanEntity
    @Parameter(title: "操作ID") var operationID: String?

    func perform() async throws -> some IntentResult {
        try await HookActions.signal(plan.id, source: .shortcut, route: .ritual, operationID: operationID ?? UUID().uuidString)
        return .result()
    }
}

struct TestConnectionIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "接続を試す"
    nonisolated init() {}
    @Parameter(title: "計画") var plan: HookPlanEntity
    @Parameter(title: "操作ID") var operationID: String?

    func perform() async throws -> some IntentResult {
        let db = try await HookActions.store(for: plan.id)
        let bindings = try await db.bindings(planID: plan.id).filter { $0.source == .shortcut }
        var bindingID = bindings.first?.id
        if bindings.count > 1 {
            let options = bindings.enumerated().map { index, binding in
                IntentChoiceOption(title: "\(index + 1). \(binding.label)")
            }
            let selected = try await requestChoice(between: options, dialog: "試す接続を選んでください")
            guard let index = options.firstIndex(of: selected) else { throw HookActionError.unavailable }
            bindingID = bindings[index].id
        }
        try await HookActions.test(db, planID: plan.id, bindingID: bindingID, operationID: operationID ?? UUID().uuidString)
        return .result()
    }
}

#if !HOOK_WIDGET_EXTENSION
nonisolated struct HookShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RecordOpportunityIntent(), phrases: ["\(.applicationName)で機会を記録"],
                    shortTitle: "機会を記録", systemImageName: "square.and.pencil")
        AppShortcut(intent: PauseHookIntent(), phrases: ["\(.applicationName)で1拍おく"],
                    shortTitle: "1拍おく", systemImageName: "pause")
        AppShortcut(intent: StartRitualIntent(), phrases: ["\(.applicationName)で儀式を始める"],
                    shortTitle: "儀式を始める", systemImageName: "list.number")
    }
}
#endif
